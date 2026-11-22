import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Integer pixel rectangle, origin top-left (as `CGImage.cropping(to:)` expects).
public struct PixelRect: Sendable, Equatable, CustomStringConvertible {
    public var x: Int
    public var y: Int
    public var width: Int
    public var height: Int

    public init(x: Int, y: Int, width: Int, height: Int) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }

    public var description: String { "\(width)×\(height) at (\(x), \(y))" }
    public var isSquare: Bool { width == height }
    var cgRect: CGRect { CGRect(x: x, y: y, width: width, height: height) }

    /// Largest centred square inside this rectangle.
    var centredSquare: PixelRect {
        let side = min(width, height)
        return PixelRect(x: x + (width - side) / 2, y: y + (height - side) / 2, width: side, height: side)
    }
}

/// What the processor decided for one image.
public struct CoverPlan: Sendable, Equatable {
    public enum Reason: String, Sendable {
        /// Already square: nothing to do.
        case alreadySquare
        /// No square found (auto mode) or mode "original": keep the image.
        case keepOriginal
        /// Bars trimmed and the rest was (almost) square.
        case trimmedSquare
        /// Artwork on a blurred copy of itself: the centred square was found.
        case centredSquare
        /// Square mode, nothing better found: centre crop.
        case centreCrop
    }

    public var reason: Reason
    /// Crop to apply; nil leaves the file untouched.
    public var crop: PixelRect?

    public init(reason: Reason, crop: PixelRect? = nil) {
        self.reason = reason
        self.crop = crop
    }
}

public enum CoverError: Error, Equatable, CustomStringConvertible {
    case unreadable
    case unwritable

    public var description: String {
        switch self {
        case .unreadable: "not a readable image"
        case .unwritable: "could not write the image"
        }
    }
}

/// Squares cover art without AI (SPEC §9): trims uniform bars, keeps squares
/// square, finds artwork centred on a blurred copy of itself, never upscales.
public enum CoverProcessor {
    public static let jpegQuality = 0.92
    /// "Within 8 % of square".
    static let squareTolerance = 0.08
    /// A row/column is a bar when ≥ 98 % of its sampled pixels are flat (within
    /// `flatness` of the line's median, i.e. JPEG noise only)…
    static let uniformShare = 0.98
    static let flatness = 12
    /// …and its colour is within this per-channel tolerance of the outermost line.
    /// Smooth blurred backgrounds vary more than bars and are not trimmed.
    static let colourTolerance = 24
    /// Luma step (0–255) that counts as an edge between artwork and background.
    static let edgeThreshold = 16
    /// Share of rows that must show both edges, and how much more often than elsewhere.
    static let edgeShare = 0.6
    static let edgeContrast = 0.25

    // MARK: - Files

    /// Processes one image in place. Untouched unless a crop was planned.
    @discardableResult
    public static func process(fileAt url: URL, mode: CoverMode) throws(CoverError) -> CoverPlan {
        guard mode != .original else { return CoverPlan(reason: .keepOriginal) }
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw .unreadable }
        // A rotated JPEG would need its EXIF orientation applied first; thumbnails never have one.
        if let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
           let orientation = properties[kCGImagePropertyOrientation as String] as? Int, orientation != 1 {
            return CoverPlan(reason: .keepOriginal)
        }
        let plan = plan(for: image, mode: mode)
        guard let crop = plan.crop else { return plan }
        guard let cropped = image.cropping(to: crop.cgRect) else { throw .unwritable }
        let type = CGImageSourceGetType(source) ?? (UTType.jpeg.identifier as CFString)
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, type, 1, nil) else { throw .unwritable }
        CGImageDestinationAddImage(destination, cropped, [kCGImageDestinationLossyCompressionQuality: jpegQuality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw .unwritable }
        do {
            try (data as Data).write(to: url, options: .atomic)
        } catch {
            throw .unwritable
        }
        return plan
    }

    // MARK: - Decision

    public static func plan(for image: CGImage, mode: CoverMode) -> CoverPlan {
        guard mode != .original, let pixels = Pixels(image) else { return CoverPlan(reason: .keepOriginal) }
        return plan(for: pixels, mode: mode)
    }

    static func plan(for pixels: Pixels, mode: CoverMode) -> CoverPlan {
        let full = PixelRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
        // 1. Trim uniform borders.
        let content = trimmedContent(pixels)
        // 2. (Almost) square content: centred exact square.
        if isNearlySquare(content) {
            if content == full && full.isSquare { return CoverPlan(reason: .alreadySquare) }
            return CoverPlan(reason: .trimmedSquare, crop: content.centredSquare)
        }
        // 3. Artwork centred on a blurred copy of itself (also checked on the whole
        //    picture, in case a smooth background was mistaken for bars).
        if let square = centredSquareWithEdges(pixels, in: content)
            ?? (content == full ? nil : centredSquareWithEdges(pixels, in: full)) {
            return CoverPlan(reason: .centredSquare, crop: square)
        }
        // 4. Square mode centre-crops; auto keeps the original.
        if mode == .square { return CoverPlan(reason: .centreCrop, crop: content.centredSquare) }
        return CoverPlan(reason: .keepOriginal)
    }

    static func isNearlySquare(_ rect: PixelRect) -> Bool {
        let longer = max(rect.width, rect.height)
        guard longer > 0 else { return false }
        return Double(abs(rect.width - rect.height)) <= squareTolerance * Double(longer)
    }

    // MARK: - Step 1: trim bars

    static func trimmedContent(_ p: Pixels) -> PixelRect {
        let full = PixelRect(x: 0, y: 0, width: p.width, height: p.height)
        // Square covers are never trimmed: a plain cover with a centred logo must
        // not shrink to the logo.
        if isNearlySquare(full) { return full }
        var top = 0, bottom = p.height, left = 0, right = p.width

        func row(_ y: Int) -> [RGB] { p.samples(row: y, from: left, to: right) }
        func column(_ x: Int) -> [RGB] { p.samples(column: x, from: top, to: bottom) }

        if let bar = uniformColour(row(0)) {
            while top < bottom - 1, isBar(row(top), bar) { top += 1 }
        }
        if let bar = uniformColour(row(p.height - 1)) {
            while bottom - 1 > top, isBar(row(bottom - 1), bar) { bottom -= 1 }
        }
        if let bar = uniformColour(column(0)) {
            while left < right - 1, isBar(column(left), bar) { left += 1 }
        }
        if let bar = uniformColour(column(p.width - 1)) {
            while right - 1 > left, isBar(column(right - 1), bar) { right -= 1 }
        }
        let content = PixelRect(x: left, y: top, width: right - left, height: bottom - top)
        // Real bars leave most of the picture (YouTube layouts keep ≥ 70 % of the short
        // side). Losing more means a blank image or a plain background: leave it alone.
        if 2 * min(content.width, content.height) < min(p.width, p.height) { return full }
        return content
    }

    /// The line's colour if the line is flat (one colour plus JPEG noise).
    static func uniformColour(_ samples: [RGB]) -> RGB? {
        guard !samples.isEmpty else { return nil }
        let median = RGB.median(samples)
        let matching = samples.reduce(0) { $0 + ($1.distance(to: median) <= flatness ? 1 : 0) }
        return Double(matching) >= uniformShare * Double(samples.count) ? median : nil
    }

    /// A flat line in (about) the bar's colour.
    static func isBar(_ samples: [RGB], _ bar: RGB) -> Bool {
        guard let colour = uniformColour(samples) else { return false }
        return colour.distance(to: bar) <= colourTolerance
    }

    // MARK: - Step 3: centred square with strong edges

    static func centredSquareWithEdges(_ p: Pixels, in content: PixelRect) -> PixelRect? {
        if content.width > content.height {
            let side = content.height
            let x1 = content.x + (content.width - side) / 2, x2 = x1 + side
            let rows = stride(from: content.y + side / 20, to: content.y + side - side / 20, by: max(1, side / 120))
            func share(_ x: Int) -> Double { edgeShare(rows.map { p.verticalEdge(at: x, row: $0, within: content) }) }
            let edges = min(share(x1), share(x2))
            let control = max(share(x1 + side / 6), share(x2 - side / 6), share((content.x + x1) / 2), share((x2 + content.x + content.width) / 2))
            guard edges >= edgeShare, edges - control >= edgeContrast else { return nil }
            // Snap to the exact columns where the edges are strongest.
            let left = strongest(near: x1) { x in rows.reduce(0) { $0 + p.verticalEdge(at: x, row: $1, within: content, shifts: 0...0) } }
            let right = strongest(near: x2) { x in rows.reduce(0) { $0 + p.verticalEdge(at: x, row: $1, within: content, shifts: 0...0) } }
            let x = abs((right - left) - side) <= 4 ? left + (right - left - side) / 2 : x1
            return PixelRect(x: min(max(0, x), p.width - side), y: content.y, width: side, height: side)
        } else if content.height > content.width {
            let side = content.width
            let y1 = content.y + (content.height - side) / 2, y2 = y1 + side
            let columns = stride(from: content.x + side / 20, to: content.x + side - side / 20, by: max(1, side / 120))
            func share(_ y: Int) -> Double { edgeShare(columns.map { p.horizontalEdge(at: y, column: $0, within: content) }) }
            let edges = min(share(y1), share(y2))
            let control = max(share(y1 + side / 6), share(y2 - side / 6), share((content.y + y1) / 2), share((y2 + content.y + content.height) / 2))
            guard edges >= edgeShare, edges - control >= edgeContrast else { return nil }
            let top = strongest(near: y1) { y in columns.reduce(0) { $0 + p.horizontalEdge(at: y, column: $1, within: content, shifts: 0...0) } }
            let bottom = strongest(near: y2) { y in columns.reduce(0) { $0 + p.horizontalEdge(at: y, column: $1, within: content, shifts: 0...0) } }
            let y = abs((bottom - top) - side) <= 4 ? top + (bottom - top - side) / 2 : y1
            return PixelRect(x: content.x, y: min(max(0, y), p.height - side), width: side, height: side)
        }
        return nil
    }

    /// Position within ±4 of `position` with the highest score (ties keep the nearest).
    static func strongest(near position: Int, score: (Int) -> Int) -> Int {
        var best = position, bestScore = score(position)
        for offset in [-1, 1, -2, 2, -3, 3, -4, 4] {
            let value = score(position + offset)
            if value > bestScore { best = position + offset; bestScore = value }
        }
        return best
    }

    static func edgeShare(_ strengths: [Int]) -> Double {
        guard !strengths.isEmpty else { return 0 }
        return Double(strengths.filter { $0 >= edgeThreshold }.count) / Double(strengths.count)
    }
}

// MARK: - Pixel access

struct RGB: Equatable {
    var r: Int
    var g: Int
    var b: Int

    var luma: Int { (r * 299 + g * 587 + b * 114) / 1000 }

    func distance(to other: RGB) -> Int { max(abs(r - other.r), abs(g - other.g), abs(b - other.b)) }

    static func median(_ colours: [RGB]) -> RGB {
        func mid(_ values: [Int]) -> Int { values.sorted()[values.count / 2] }
        return RGB(r: mid(colours.map(\.r)), g: mid(colours.map(\.g)), b: mid(colours.map(\.b)))
    }
}

/// RGBA8 copy of an image in sRGB, row 0 at the top.
struct Pixels {
    let width: Int
    let height: Int
    let bytes: [UInt8]

    /// At most this many samples per line.
    static let samplesPerLine = 256

    init?(_ image: CGImage) {
        let width = image.width, height = image.height
        guard width > 0, height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                          bytesPerRow: width * 4, space: space,
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { return nil }
        self.width = width
        self.height = height
        self.bytes = bytes
    }

    func rgb(_ x: Int, _ y: Int) -> RGB {
        let i = (y * width + x) * 4
        return RGB(r: Int(bytes[i]), g: Int(bytes[i + 1]), b: Int(bytes[i + 2]))
    }

    func luma(_ x: Int, _ y: Int) -> Int { rgb(x, y).luma }

    func samples(row y: Int, from start: Int, to end: Int) -> [RGB] {
        positions(from: start, to: end).map { rgb($0, y) }
    }

    func samples(column x: Int, from start: Int, to end: Int) -> [RGB] {
        positions(from: start, to: end).map { rgb(x, $0) }
    }

    private func positions(from start: Int, to end: Int) -> [Int] {
        let count = end - start
        guard count > 0 else { return [] }
        let n = min(count, Self.samplesPerLine)
        return (0..<n).map { start + $0 * count / n }
    }

    /// Contrast across the boundary between columns x−1 and x in one row,
    /// tolerating a boundary up to 2 px off by default: max |mean(3 px left) − mean(3 px right)|.
    func verticalEdge(at x: Int, row y: Int, within rect: PixelRect, shifts: ClosedRange<Int> = -2...2) -> Int {
        var best = 0
        for shift in shifts {
            let edge = x + shift
            guard edge - 3 >= rect.x, edge + 3 <= rect.x + rect.width else { continue }
            let left = (luma(edge - 3, y) + luma(edge - 2, y) + luma(edge - 1, y)) / 3
            let right = (luma(edge, y) + luma(edge + 1, y) + luma(edge + 2, y)) / 3
            best = max(best, abs(left - right))
        }
        return best
    }

    /// Same as `verticalEdge`, for the boundary between rows y−1 and y.
    func horizontalEdge(at y: Int, column x: Int, within rect: PixelRect, shifts: ClosedRange<Int> = -2...2) -> Int {
        var best = 0
        for shift in shifts {
            let edge = y + shift
            guard edge - 3 >= rect.y, edge + 3 <= rect.y + rect.height else { continue }
            let above = (luma(x, edge - 3) + luma(x, edge - 2) + luma(x, edge - 1)) / 3
            let below = (luma(x, edge) + luma(x, edge + 1) + luma(x, edge + 2)) / 3
            best = max(best, abs(above - below))
        }
        return best
    }
}
