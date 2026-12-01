import AppKit
import CratediggerKit
import Foundation
import SwiftUI

/// DEBUG-only launch arguments that put the UI into a state for screenshots and
/// checks without clicking (docs/PLAN.md, "Screenshots"). Release builds ignore them.
///   --demo-auto-install       start the first-run install right away
///   --demo-not-now            answer the welcome screen with Not Now
///   --demo-open-settings      open the Settings window
///   --demo-settings-tab <tab> open Settings on general|music|video|network|tools|advanced
///   --demo-panel              the menu bar panel in a window (the real one needs a click)
///   --demo-clipboard-link     the panel as if a link were in the clipboard
///   --demo-notifications      real notifications although this is a test home
///   --demo-quit-yes           answer the quit question with Quit
///   --demo-paste <text>       put text into the smart field (real detection and probe)
///   --demo-download           press Download once the link is recognised
///   --demo-max <n>            limit the download to n items
///   --demo-mode music|video   choose the mode without remembering it
///   --demo-tab library|…      open a sidebar section
///   --demo-appearance light|dark  look, whatever the Mac uses
///   --demo-options            open the Options sheet with the link
enum DemoOptions {
    #if DEBUG
    private static let arguments = CommandLine.arguments
    static var autoInstall: Bool { arguments.contains("--demo-auto-install") }
    static var openSettings: Bool { arguments.contains("--demo-open-settings") || settingsTab != nil }
    static var settingsTab: String? { value(after: "--demo-settings-tab") }
    static var notifications: Bool { arguments.contains("--demo-notifications") }
    static var confirmsQuit: Bool { arguments.contains("--demo-quit-yes") }
    static var clipboardLink: Bool { arguments.contains("--demo-clipboard-link") }
    static var showsOptions: Bool { arguments.contains("--demo-options") }
    /// Screenshots of other things than the question.
    static var skipsResumeOffer: Bool { arguments.contains("--demo-tab") || arguments.contains("--demo-panel") }

    static func value(after flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    static func applyLaunchState(to app: AppModel) {
        if arguments.contains(where: { $0.hasPrefix("--demo-") }) { lookActive() }
        if let look = value(after: "--demo-appearance") { NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
        if let tab = value(after: "--demo-tab").flatMap(SidebarItem.init(rawValue:)) { app.selection = tab }
        if arguments.contains("--demo-panel") { showPanel(app) }
        if arguments.contains("--demo-not-now") {
            Task {
                try? await Task.sleep(for: .seconds(2))
                app.tools.showsOnboarding = false
            }
        }
        guard let text = value(after: "--demo-paste") else { return }
        app.field.text = text
        Task {
            for _ in 0..<300 where !app.field.hasDetection { try? await Task.sleep(for: .milliseconds(100)) }
            if let mode = value(after: "--demo-mode").flatMap(MediaMode.init(rawValue:)) { app.field.overrideMode(mode) }
            guard arguments.contains("--demo-download") else { return }
            for _ in 0..<600 where !app.field.canDownload { try? await Task.sleep(for: .milliseconds(200)) }
            if let max = value(after: "--demo-max").flatMap(Int.init) { app.field.options.filters.maxDownloads = max }
            app.field.download()
        }
    }

    /// Screenshots look like real use only when the window looks active. Nobody loses the
    /// keyboard to one: the windows only believe they are in front.
    private static func lookActive() {
        let yes: @convention(block) (AnyObject) -> Bool = { _ in true }
        func override(_ type: AnyClass, _ name: String) {
            guard let method = class_getInstanceMethod(type, NSSelectorFromString(name)) else { return }
            method_setImplementation(method, imp_implementationWithBlock(yes))
        }
        override(NSApplication.self, "isActive")
        for name in ["isKeyWindow", "isMainWindow", "hasKeyAppearance", "hasMainAppearance", "_hasActiveAppearance"] { override(NSWindow.self, name) }
        Task {
            for _ in 0..<5 {
                for window in NSApp.windows where window.isVisible {
                    NotificationCenter.default.post(name: NSWindow.didBecomeKeyNotification, object: window)
                    NotificationCenter.default.post(name: NSWindow.didBecomeMainNotification, object: window)
                    window.contentView?.superview?.needsDisplay = true
                }
                NotificationCenter.default.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
                try? await Task.sleep(for: .milliseconds(700))
            }
        }
    }

    private static func showPanel(_ app: AppModel) {
        let view = MenuBarPanel().environment(app).environment(app.tools).environment(app.settings)
            .background(.regularMaterial, in: .rect(cornerRadius: 16))
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.styleMask = [.borderless]
        window.title = "Menu Bar Panel"
        window.isOpaque = false
        window.backgroundColor = .clear
        window.level = .floating
        window.center()
        window.orderFrontRegardless()
        panel = window
    }

    private static var panel: NSWindow?
    #else
    static let autoInstall = false
    static let openSettings = false
    static let settingsTab: String? = nil
    static let notifications = false
    static let confirmsQuit = false
    static let clipboardLink = false
    static let showsOptions = false
    static let skipsResumeOffer = false
    static func applyLaunchState(to app: AppModel) {}
    #endif
}
