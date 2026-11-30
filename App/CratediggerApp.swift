import CratediggerKit
import SwiftUI

/// Custom entry point: `--cover` runs the cover-art hook as a command-line tool
/// (called by yt-dlp during downloads) without starting any UI.
@main
enum CratediggerMain {
    static func main() {
        let arguments = CommandLine.arguments
        if arguments.count > 1, arguments[1] == "--cover" {
            exit(CoverCLI.run(arguments: Array(arguments.dropFirst(2))))
        }
        CratediggerApp.main()
    }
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
