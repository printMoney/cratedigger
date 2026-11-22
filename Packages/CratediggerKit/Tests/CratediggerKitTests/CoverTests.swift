import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import CratediggerKit

/// Generated stand-ins for real thumbnails (SPEC §9 fixture list). Coordinates are
/// top-left based; drawing is deterministic so results are stable.
enum TestImage {
    struct Rect {
        var x: Int, y: Int, width: Int, height: Int
    }

    static let palettes: [(CGColor, CGColor)] = [
        (CGColor(red: 0.92, green: 0.34, blue: 0.27, alpha: 1), CGColor(red: 0.28, green: 0.48, blue: 0.92, alpha: 1)),
        (CGColor(red: 0.95, green: 0.80, blue: 0.30, alpha: 1), CGColor(red: 0.35, green: 0.75, blue: 0.45, alpha: 1)),
        (CGColor(red: 0.85, green: 0.45, blue: 0.85, alpha: 1), CGColor(red: 0.95, green: 0.65, blue: 0.35, alpha: 1)),
    ]

    /// A canvas filled with one colour (black bars by default).
    static func canvas(_ width: Int, _ height: Int, fill: CGColor = CGColor(gray: 0, alpha: 1)) -> CGContext {
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(fill)
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        return context
    }

    static func flipped(_ rect: Rect, in context: CGContext) -> CGRect {
        CGRect(x: rect.x, y: context.height - rect.y - rect.height, width: rect.width, height: rect.height)
    }

    /// "Artwork": a bright diagonal gradient with a few discs and fine texture
    /// (real pictures are never perfectly smooth at their edges).
    static func drawArt(_ context: CGContext, _ rect: Rect, seed: Int = 0, dim: Double = 1) {
        let area = flipped(rect, in: context)
        let (start, end) = palettes[seed % palettes.count]
        context.saveGState()
        context.clip(to: area)
        let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: [start, end] as CFArray, locations: [0, 1])!
        context.drawLinearGradient(gradient, start: CGPoint(x: area.minX, y: area.maxY), end: CGPoint(x: area.maxX, y: area.minY), options: [])
        var state = UInt64(seed + 7) &* 6_364_136_223_846_793_005
        func random() -> Double {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Double(state >> 11) / Double(1 << 53)
        }
        let side = min(area.width, area.height)
        for _ in 0..<6 {
            let radius = side * (0.05 + random() * 0.15)
            let center = CGPoint(x: area.minX + random() * area.width, y: area.minY + random() * area.height)
            context.setFillColor(CGColor(red: 0.4 + random() * 0.6, green: 0.4 + random() * 0.6, blue: 0.4 + random() * 0.6, alpha: 1))
            context.fillEllipse(in: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
        }
        let specks = Int(area.width * area.height / 1600)
        for _ in 0..<specks {
            let size = CGSize(width: 3 + random() * 14, height: 3 + random() * 14)
            let origin = CGPoint(x: area.minX - 16 + random() * (area.width + 16), y: area.minY - 16 + random() * (area.height + 16))
            context.setFillColor(CGColor(red: random(), green: random(), blue: random(), alpha: 0.35))
            context.fill(CGRect(origin: origin, size: size))
        }
        if dim < 1 {
            context.setFillColor(CGColor(gray: 0, alpha: 1 - dim))
            context.fill(area)
        }
        context.restoreGState()
    }

    static func writeJPEG(_ context: CGContext, to url: URL, quality: Double = 0.85) throws {
        let image = try #require(context.makeImage())
        let destination = try #require(CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
    }

    static func size(of url: URL) throws -> (width: Int, height: Int) {
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
        return (image.width, image.height)
    }

    // The fixtures named in SPEC §9.

    static func pillarbox() -> CGContext {
        let c = canvas(1280, 720); drawArt(c, Rect(x: 280, y: 0, width: 720, height: 720)); return c
    }

    static func letterbox() -> CGContext {
        let c = canvas(720, 1000); drawArt(c, Rect(x: 0, y: 140, width: 720, height: 720), seed: 1); return c
    }

    static func windowbox() -> CGContext {
        let c = canvas(1280, 720); drawArt(c, Rect(x: 340, y: 60, width: 600, height: 600), seed: 2); return c
    }

    /// The common upload layout: the artwork, sharp, centred on a blurred and
    /// darkened copy of itself that fills the 16:9 frame.
    static func blurredBackground() -> CGContext {
        let art = canvas(1280, 1280)
        drawArt(art, Rect(x: 0, y: 0, width: 1280, height: 1280))
        let blurred = CIImage(cgImage: art.makeImage()!).clampedToExtent()
            .applyingGaussianBlur(sigma: 30)
            .cropped(to: CGRect(x: 0, y: 280, width: 1280, height: 720))
        let c = canvas(1280, 720)
        let background = CIContext().createCGImage(blurred, from: CGRect(x: 0, y: 280, width: 1280, height: 720))!
        c.draw(background, in: CGRect(x: 0, y: 0, width: 1280, height: 720))
        c.setFillColor(CGColor(gray: 0, alpha: 0.45))
        c.fill(CGRect(x: 0, y: 0, width: 1280, height: 720))
        drawArt(c, Rect(x: 280, y: 0, width: 720, height: 720))
        return c
    }

    /// A plain cover with a small centred logo.
    static func plainCoverWithLogo(_ width: Int, _ height: Int) -> CGContext {
        let c = canvas(width, height, fill: CGColor(gray: 0.96, alpha: 1))
        let side = min(width, height) / 3
        drawArt(c, Rect(x: (width - side) / 2, y: (height - side) / 2, width: side, height: side))
        return c
    }

    static func fullBleedPhoto() -> CGContext {
        let c = canvas(1280, 720); drawArt(c, Rect(x: 0, y: 0, width: 1280, height: 720), seed: 1); return c
    }

    static func alreadySquare() -> CGContext {
        let c = canvas(640, 640); drawArt(c, Rect(x: 0, y: 0, width: 640, height: 640), seed: 2); return c
    }

    /// YouTube's 120×90 default.jpg of a still-image upload: square art, bars all round.
    static func tiny() -> CGContext {
        let c = canvas(120, 90); drawArt(c, Rect(x: 26, y: 11, width: 68, height: 68)); return c
    }

    /// 4:3 hqdefault (480×360): letterboxed 16:9 frame that itself pillarboxes square art.
    static func hqdefaultWithBars() -> CGContext {
        let c = canvas(480, 360); drawArt(c, Rect(x: 105, y: 45, width: 270, height: 270), seed: 1); return c
    }

    /// 4:3 hqdefault of an ordinary 16:9 video: bars top and bottom only.
    static func hqdefaultWidePhoto() -> CGContext {
        let c = canvas(480, 360); drawArt(c, Rect(x: 0, y: 45, width: 480, height: 270), seed: 2); return c
    }
}

@Suite("CoverProcessor")
struct CoverProcessorTests {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/cover-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func file(_ name: String, _ context: CGContext) throws -> URL {
        let url = folder.appending(path: "\(name).jpg")
        try TestImage.writeJPEG(context, to: url)
        return url
    }

    @Test func pillarboxBecomesTheSquareArt() throws {
        let url = try file("pillarbox", TestImage.pillarbox())
        let plan = try CoverProcessor.process(fileAt: url, mode: .auto)
        #expect(plan.reason == .trimmedSquare)
        let crop = try #require(plan.crop)
        #expect(crop.width == 720 && crop.height == 720)
        #expect(abs(crop.x - 280) <= 8 && crop.y == 0)
        #expect(try TestImage.size(of: url) == (720, 720))
    }

    @Test func letterboxBecomesTheSquareArt() throws {
        let url = try file("letterbox", TestImage.letterbox())
        let plan = try CoverProcessor.process(fileAt: url, mode: .auto)
        #expect(plan.reason == .trimmedSquare)
        let crop = try #require(plan.crop)
        #expect(crop.width == 720 && crop.height == 720 && abs(crop.y - 140) <= 8)
    }

    @Test func barsOnAllSidesAreTrimmed() throws {
        let url = try file("windowbox", TestImage.windowbox())
        let crop = try #require(try CoverProcessor.process(fileAt: url, mode: .auto).crop)
        #expect(crop.isSquare)
        #expect(abs(crop.width - 600) <= 8)
        #expect(abs(crop.x - 340) <= 8 && abs(crop.y - 60) <= 8)
    }

    @Test func artOnBlurredCopyOfItselfIsFound() throws {
        let url = try file("blurred", TestImage.blurredBackground())
        let plan = try CoverProcessor.process(fileAt: url, mode: .auto)
        #expect(plan == CoverPlan(reason: .centredSquare, crop: PixelRect(x: 280, y: 0, width: 720, height: 720)))
        #expect(try TestImage.size(of: url) == (720, 720))
    }

    /// Step 3 on its own: strong edges at x = (w − h)/2 and (w + h)/2, and nowhere else.
    @Test func edgeDetectionNeedsBothEdgesAndQuietSurroundings() throws {
        func pixels(_ context: CGContext) throws -> Pixels {
            let image = try #require(context.makeImage())
            return try #require(Pixels(image))
        }
        let full = PixelRect(x: 0, y: 0, width: 1280, height: 720)
        let blurred = try pixels(TestImage.blurredBackground())
        #expect(CoverProcessor.centredSquareWithEdges(blurred, in: full) == PixelRect(x: 280, y: 0, width: 720, height: 720))
        #expect(CoverProcessor.centredSquareWithEdges(try pixels(TestImage.fullBleedPhoto()), in: full) == nil)
        // Pillarbox bars are edges too, but trimming handles them first; portrait works the same way.
        let portrait = TestImage.canvas(720, 1280)
        TestImage.drawArt(portrait, TestImage.Rect(x: 0, y: 280, width: 720, height: 720))
        #expect(CoverProcessor.centredSquareWithEdges(try pixels(portrait), in: PixelRect(x: 0, y: 0, width: 720, height: 1280))
            == PixelRect(x: 0, y: 280, width: 720, height: 720))
    }

    @Test func plainCoversAreNotShrunkToTheirLogo() throws {
        // Square cover: never trimmed.
        let square = try file("plain-square", TestImage.plainCoverWithLogo(900, 900))
        #expect(try CoverProcessor.process(fileAt: square, mode: .square) == CoverPlan(reason: .alreadySquare))
        // Wide frame with a plain background: trimming would lose most of the picture, so it is not "bars".
        let wide = try file("plain-wide", TestImage.plainCoverWithLogo(1280, 720))
        #expect(try CoverProcessor.process(fileAt: wide, mode: .auto) == CoverPlan(reason: .keepOriginal))
        #expect(try TestImage.size(of: wide) == (1280, 720))
    }

    @Test func fullBleedPhotoIsKeptInAutoAndCentreCroppedInSquare() throws {
        let url = try file("photo", TestImage.fullBleedPhoto())
        let before = try Data(contentsOf: url)
        #expect(try CoverProcessor.process(fileAt: url, mode: .auto) == CoverPlan(reason: .keepOriginal))
        #expect(try Data(contentsOf: url) == before)
        let square = try CoverProcessor.process(fileAt: url, mode: .square)
        #expect(square == CoverPlan(reason: .centreCrop, crop: PixelRect(x: 280, y: 0, width: 720, height: 720)))
        #expect(try TestImage.size(of: url) == (720, 720))
    }

    @Test func alreadySquareIsNotTouched() throws {
        let url = try file("square", TestImage.alreadySquare())
        let before = try Data(contentsOf: url)
        #expect(try CoverProcessor.process(fileAt: url, mode: .square) == CoverPlan(reason: .alreadySquare))
        #expect(try Data(contentsOf: url) == before)
    }

    @Test func tinyThumbnailIsCroppedNeverUpscaled() throws {
        let url = try file("tiny", TestImage.tiny())
        let plan = try CoverProcessor.process(fileAt: url, mode: .auto)
        #expect(plan.reason == .trimmedSquare)
        let size = try TestImage.size(of: url)
        #expect(size.width == size.height)
        #expect((62...74).contains(size.width))
    }

    @Test func hqdefaultWithBarsAroundSquareArt() throws {
        let url = try file("hqdefault", TestImage.hqdefaultWithBars())
        let crop = try #require(try CoverProcessor.process(fileAt: url, mode: .auto).crop)
        #expect(crop.isSquare && abs(crop.width - 270) <= 8)
        #expect(abs(crop.x - 105) <= 8 && abs(crop.y - 45) <= 8)
    }

    @Test func hqdefaultOfWideVideoDependsOnMode() throws {
        let url = try file("hq-wide", TestImage.hqdefaultWidePhoto())
        #expect(try CoverProcessor.process(fileAt: url, mode: .auto) == CoverPlan(reason: .keepOriginal))
        let plan = try CoverProcessor.process(fileAt: url, mode: .square)
        #expect(plan.reason == .centreCrop)
        let crop = try #require(plan.crop)
        // Bars are trimmed first, so the square comes from the picture, not the bars.
        #expect(crop.isSquare && abs(crop.width - 270) <= 8 && abs(crop.y - 45) <= 8)
        #expect(abs(crop.x - (480 - crop.width) / 2) <= 1)
    }

    @Test func originalModeAndBlankImagesAreLeftAlone() throws {
        let url = try file("original", TestImage.pillarbox())
        let before = try Data(contentsOf: url)
        #expect(try CoverProcessor.process(fileAt: url, mode: .original) == CoverPlan(reason: .keepOriginal))
        #expect(try Data(contentsOf: url) == before)
        let blank = try file("blank", TestImage.canvas(480, 360))
        #expect(try CoverProcessor.process(fileAt: blank, mode: .auto) == CoverPlan(reason: .keepOriginal))
    }

    @Test func croppedFileIsAJPEGAtHighQuality() throws {
        let url = try file("quality", TestImage.pillarbox())
        try CoverProcessor.process(fileAt: url, mode: .auto)
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetType(source) as String? == UTType.jpeg.identifier)
        #expect(CoverProcessor.jpegQuality == 0.92)
    }

    @Test func unreadableFileThrows() throws {
        let url = folder.appending(path: "garbage.jpg")
        try Data("not an image".utf8).write(to: url)
        #expect(throws: CoverError.unreadable) { try CoverProcessor.process(fileAt: url, mode: .auto) }
    }
}

@Suite("CoverCLI")
struct CoverCLITests {
    @Test func alwaysExitsZeroAndLogsFailures() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/cli-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let good = folder.appending(path: "good.jpg")
        try TestImage.writeJPEG(TestImage.fullBleedPhoto(), to: good)
        let garbage = folder.appending(path: "garbage.jpg")
        try Data("nope".utf8).write(to: garbage)

        var log: [String] = []
        let status = CoverCLI.run(arguments: ["--mode", "square", good.path, garbage.path, folder.appending(path: "missing.jpg").path]) { log.append($0) }
        #expect(status == 0)
        #expect(try TestImage.size(of: good) == (720, 720))
        #expect(log.count == 2)
        #expect(log.allSatisfy { $0.hasPrefix("cover: ") && $0.contains("not a readable image") })
    }

    @Test func parsesModesAndSeparator() throws {
        var log: [String] = []
        #expect(CoverCLI.run(arguments: []) { log.append($0) } == 0)
        #expect(log.last?.contains("no image given") == true)
        log.removeAll()
        #expect(CoverCLI.run(arguments: ["--mode=sideways", "--", "--mode"]) { log.append($0) } == 0)
        #expect(log.first == "cover: unknown mode \"sideways\", using auto")
        #expect(log.last?.hasPrefix("cover: --mode:") == true)
    }
}
