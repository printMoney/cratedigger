import AppKit
import CratediggerKit
import SwiftUI

/// Custom entry point: `--cover` runs the cover-art hook as a command-line tool
/// (called by yt-dlp during downloads) without starting any UI.
@main
enum CratediggerMain {
    private static var lock: InstanceLock?

    static func main() {
        let arguments = CommandLine.arguments
        if arguments.count > 1, arguments[1] == "--cover" {
            exit(CoverCLI.run(arguments: Array(arguments.dropFirst(2))))
        }
        let file = AppPaths.standard().instanceLock
        lock = InstanceLock(file: file)
        guard lock != nil else {
            showRunningCopy(holding: file)
            exit(0)
        }
        CratediggerApp.main()
    }

    /// Another Cratedigger already works in these folders: bring that one to the front.
    private static func showRunningCopy(holding file: URL) {
        DistributedNotificationCenter.default().postNotificationName(.showCratedigger, object: file.path, deliverImmediately: true)
        guard let pid = InstanceLock.holder(of: file), let other = NSRunningApplication(processIdentifier: pid), let url = other.bundleURL else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let done = DispatchSemaphore(value: 0)
        NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in done.signal() }
        _ = done.wait(timeout: .now() + 3)
    }
}

extension Notification.Name {
    /// A second copy was opened: the running one shows its window.
    nonisolated static let showCratedigger = Notification.Name("\(AppInfo.bundleIdentifier).show")
}

struct CratediggerApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var tools: ToolsModel
    @State private var settings: AppSettings
    @State private var app: AppModel

    init() {
        // One set of models, shared with the app delegate (quitting, Dock, hotkey).
        let app = AppDelegate.app ?? AppModel(tools: ToolsModel(), settings: AppSettings())
        AppDelegate.app = app
        AppDelegate.tools = app.tools
        _tools = State(initialValue: app.tools)
        _settings = State(initialValue: app.settings)
        _app = State(initialValue: app)
    }

    var body: some Scene {
        Window(AppInfo.name, id: "main") {
            MainView()
                .environment(app)
                .environment(tools)
                .environment(settings)
        }
        .defaultSize(width: 1080, height: 720)
        // Opening the app opens its window, even if it was closed when the app last quit.
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands { WindowCommands(app: app) }
        Settings {
            SettingsView()
                .environment(tools)
                .environment(app)
                .environment(settings)
        }
        MenuBarExtra(isInserted: Binding(get: { settings.showMenuBarIcon }, set: { settings.showMenuBarIcon = $0 })) {
            MenuBarPanel()
                .environment(tools)
                .environment(app)
                .environment(settings)
        } label: {
            MenuBarIcon()
                .environment(app)
        }
        .menuBarExtraStyle(.window)
    }
}

/// Reopening the main window needs SwiftUI's `openWindow`, also when no window is left.
private struct WindowCommands: Commands {
    let app: AppModel
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        let _ = remember()
        CommandGroup(after: .toolbar) {
            Button("Show Downloads") {
                app.selection = .downloads
                app.showMainWindow()
            }
            .keyboardShortcut("0")
        }
    }

    private func remember() {
        let openWindow = openWindow
        app.openMainWindow = { openWindow(id: "main") }
    }
}
