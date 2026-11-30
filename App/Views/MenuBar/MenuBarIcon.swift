import AppKit
import CratediggerKit
import SwiftUI

/// The menu bar icon: an arrow in a circle, whose ring fills up while downloads run.
struct MenuBarIcon: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Image(nsImage: MenuBarImage.image(for: app.summary))
            .accessibilityLabel(app.summary.text.map { "\(AppInfo.name), \($0)" } ?? AppInfo.name)
    }
}

/// A drawn template image is the safe choice for the menu bar (SPEC §14).
enum MenuBarImage {
    private static var cache: [Int: NSImage] = [:]

    static func image(for summary: QueueSummary) -> NSImage {
        // 40 steps are plenty for 18 points and keep redraws rare.
        let step = summary.fraction.map { Int(($0 * 40).rounded()) } ?? -1
        if let known = cache[step] { return known }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { rect in
            draw(in: rect, step: step)
            return true
        }
        image.isTemplate = true
        cache[step] = image
        return image
    }

    private static func draw(in rect: NSRect, step: Int) {
        let center = NSPoint(x: rect.midX, y: rect.midY)
        let radius = rect.width / 2 - 2
        let ring = NSBezierPath()
        ring.appendArc(withCenter: center, radius: radius, startAngle: 0, endAngle: 360)
        ring.lineWidth = 1.6
        NSColor.black.withAlphaComponent(step < 0 ? 1 : 0.3).setStroke()
        ring.stroke()
        if step >= 0 {
            let done = NSBezierPath()
            done.appendArc(withCenter: center, radius: radius, startAngle: 90, endAngle: 90 - 360 * CGFloat(max(step, 1)) / 40, clockwise: true)
            done.lineWidth = 2
            done.lineCapStyle = .round
            NSColor.black.setStroke()
            done.stroke()
        }
        let arrow = NSBezierPath()
        arrow.move(to: NSPoint(x: center.x, y: center.y + 3.6))
        arrow.line(to: NSPoint(x: center.x, y: center.y - 3.4))
        arrow.move(to: NSPoint(x: center.x - 2.8, y: center.y - 0.8))
        arrow.line(to: NSPoint(x: center.x, y: center.y - 3.6))
        arrow.line(to: NSPoint(x: center.x + 2.8, y: center.y - 0.8))
        arrow.lineWidth = 1.6
        arrow.lineCapStyle = .round
        arrow.lineJoinStyle = .round
        NSColor.black.setStroke()
        arrow.stroke()
    }
}
