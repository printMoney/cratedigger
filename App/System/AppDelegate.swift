import AppKit
import CratediggerKit
import Observation
import SwiftUI

/// Keeps Cratedigger running without a window, quits cleanly, shows the Dock icon only while
/// a window is open, and owns the hotkey, notifications and Dock tile (SPEC §5, §14).
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set when the app's models are created, before the app finishes launching.
    static var app: AppModel?
    static var tools: ToolsModel?

    private let hotKeys = HotKeyCenter()
    private let notifier = Notifier()
    private let dock = DockTile()
    private var quitting = false

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard let app = Self.app, let tools = Self.tools else { return }
        notifier.app = app
        notifier.start()
        app.notify = { [notifier] in notifier.post($0) }
        app.tell = { [notifier] in notifier.tell($0) }
        app.summaryChanged = { [dock] in dock.update($0) }
        hotKeys.action = { [weak app] in app?.downloadClipboard() }
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.willCloseNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didChangeOcclusionStateNotification, NSApplication.didUnhideNotification] {
            NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateDockIconSoon() }
            }
        }
        // An open sheet or question must not keep the app from quitting, or the Mac from shutting down.
        NotificationCenter.default.addObserver(forName: NSWindow.willBeginSheetNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in
                for sheet in NSApp.windows.flatMap(\.sheets) { sheet.preventsApplicationTerminationWhenModal = false }
            }
        }
        DistributedNotificationCenter.default().addObserver(forName: .showCratedigger, object: app.basePaths.instanceLock.path, queue: .main) { [weak app] _ in
            MainActor.assumeIsolated { app?.showMainWindow() }
        }
        // Without a window (login item), nothing else starts them.
        tools.launch()
        app.launch()
        followSettings()
        if Self.launchedAtLogin, app.settings.keepRunning, app.settings.showMenuBarIcon {
            NSApp.windows.first(where: \.isMainDownloadsWindow)?.close()
        } else {
            // macOS may still remember the window as closed.
            Task {
                try? await Task.sleep(for: .milliseconds(400))
                if !app.isMainWindowOpen { app.showMainWindow() }
            }
        }
        updateDockIconSoon()
    }

    // MARK: - Settings that act on the system

    private func followSettings() {
        guard let settings = Self.app?.settings else { return }
        withObservationTracking {
            // Test homes leave the user's shortcuts alone.
            let isTest = !(ProcessInfo.processInfo.environment["CRATEDIGGER_HOME"] ?? "").isEmpty
            hotKeys.register(isTest ? nil : settings.hotKey)
            _ = settings.keepRunning
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.followSettings()
                self?.updateDockIconSoon()
            }
        }
    }

    // MARK: - Windows and Dock icon

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Self.app?.settings.keepRunning == false
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !NSApp.windows.contains(where: { $0.isMainDownloadsWindow && $0.isVisible }) { Self.app?.showMainWindow() }
        return true
    }

    private func updateDockIconSoon() {
        // A closing window still counts as visible during its notification.
        Task {
            try? await Task.sleep(for: .milliseconds(120))
            // Hidden (⌘H, Hide Others): its windows are only out of sight.
            guard !NSApp.isHidden else { return }
            let hasWindow = NSApp.windows.contains { ($0.isVisible || $0.isMiniaturized) && $0.canBecomeMain && $0.styleMask.contains(.titled) }
            let policy: NSApplication.ActivationPolicy = hasWindow || Self.app?.settings.keepRunning == false ? .regular : .accessory
            guard NSApp.activationPolicy() != policy, !quitting else { return }
            NSApp.setActivationPolicy(policy)
            if policy == .regular { NSApp.activate() }
        }
    }

    // MARK: - Quitting

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let app = Self.app, !quitting else { return .terminateNow }
        let active = app.summary.active
        if active > 0, !Self.isSystemShuttingDown, !confirmQuit(active) { return .terminateCancel }
        quitting = true
        // Nothing here may wait for the main thread: it is busy waiting for this answer
        // (a main-actor task would never run when Quit comes from one).
        let finish = app.stopForQuit()
        Task.detached {
            await finish()
            let modes = [CFRunLoopMode.commonModes!.rawValue as String, RunLoop.Mode.modalPanel.rawValue] as CFArray
            CFRunLoopPerformBlock(CFRunLoopGetMain(), modes) {
                MainActor.assumeIsolated { NSApp.reply(toApplicationShouldTerminate: true) }
            }
            CFRunLoopWakeUp(CFRunLoopGetMain())
        }
        return .terminateLater
    }

    private func confirmQuit(_ active: Int) -> Bool {
        if DemoOptions.confirmsQuit { return true }
        let alert = NSAlert()
        alert.messageText = active == 1 ? localized("Quit while a download is running?") : localized("Quit while \(active) downloads are running?")
        alert.informativeText = localized("They stop now. At the next launch Cratedigger offers to continue them.")
        alert.addButton(withTitle: localized("Quit"))
        alert.addButton(withTitle: localized("Cancel"))
        alert.window.preventsApplicationTerminationWhenModal = false // logging out while it is open
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Logging out, restarting or shutting down: never hold that up with a question.
    private static var isSystemShuttingDown: Bool {
        guard let event = NSAppleEventManager.shared().currentAppleEvent,
              let reason = event.attributeDescriptor(forKeyword: AEKeyword(kAEQuitReason))?.enumCodeValue else { return false }
        return [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAEShowShutdownDialog, kAERestart, kAEShutDown].contains(reason)
    }

    private static var launchedAtLogin: Bool {
        let event = NSAppleEventManager.shared().currentAppleEvent
        return event?.eventID == kAEOpenApplication
            && event?.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue == OSType(keyAELaunchedAsLogInItem)
    }
}
