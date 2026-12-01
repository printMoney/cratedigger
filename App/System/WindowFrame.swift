import AppKit
import SwiftUI

/// Remembers where the main window was and how big. (SwiftUI's own memory goes with state
/// restoration, which is off so that opening the app always opens the window; test homes keep
/// theirs in their own preferences.)
struct WindowFrameKeeper: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { KeeperView() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class KeeperView: NSView {
        private static let key = "mainWindowFrame"
        private var observers: [any NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            restore(window)
            for name in [NSWindow.didMoveNotification, NSWindow.didResizeNotification] {
                observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak window] _ in
                    MainActor.assumeIsolated {
                        guard let window, window.isVisible, !window.styleMask.contains(.fullScreen) else { return }
                        UserDefaults.app.set(NSStringFromRect(window.frame), forKey: Self.key)
                    }
                })
            }
        }

        private func restore(_ window: NSWindow) {
            guard let saved = UserDefaults.app.string(forKey: Self.key).map(NSRectFromString), saved.width >= 400, saved.height >= 300,
                  // A screen that isn't connected any more: let macOS place the window.
                  NSScreen.screens.contains(where: { $0.visibleFrame.intersection(saved).width > 200 && $0.visibleFrame.intersection(saved).height > 100 })
            else { return }
            window.setFrame(saved, display: false)
        }
    }
}
