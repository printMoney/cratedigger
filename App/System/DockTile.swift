import AppKit
import CratediggerKit

/// Dock: a badge with the number of active downloads and a progress bar (SPEC §14).
final class DockTile {
    private var shownBadge: String?
    private var shownFraction: Double?

    func update(_ summary: QueueSummary) {
        let tile = NSApp.dockTile
        let badge = summary.active > 0 ? summary.active.formatted() : nil
        if badge != shownBadge {
            shownBadge = badge
            tile.badgeLabel = badge
        }
        let fraction = summary.fraction.map { ($0 * 100).rounded() / 100 }
        guard fraction != shownFraction else { return }
        shownFraction = fraction
        if let fraction {
            let view = tile.contentView as? DockProgressView ?? DockProgressView()
            view.fraction = fraction
            tile.contentView = view
        } else {
            tile.contentView = nil
        }
        tile.display()
    }
}

private final class DockProgressView: NSView {
    var fraction = 0.0

    override func draw(_ dirtyRect: NSRect) {
        // (applicationIconImage can be a placeholder until macOS has noticed a new version.)
        (NSImage(named: "AppIcon") ?? NSApp.applicationIconImage).draw(in: bounds)
        // Inside the icon's shape, which leaves about a tenth free on every side.
        let bar = NSRect(x: bounds.width * 0.18, y: bounds.height * 0.13, width: bounds.width * 0.64, height: bounds.height * 0.1)
        let radius = bar.height / 2
        NSColor.black.withAlphaComponent(0.55).setFill()
        NSBezierPath(roundedRect: bar, xRadius: radius, yRadius: radius).fill()
        let inner = bar.insetBy(dx: 1.5, dy: 1.5)
        let filled = NSRect(x: inner.minX, y: inner.minY, width: max(inner.height, inner.width * fraction), height: inner.height)
        NSColor.controlAccentColor.setFill()
        NSBezierPath(roundedRect: filled, xRadius: inner.height / 2, yRadius: inner.height / 2).fill()
    }
}
