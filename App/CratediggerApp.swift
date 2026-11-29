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
    @State private var tools: ToolsModel
    @State private var settings: AppSettings
    @State private var app: AppModel

    init() {
        let tools = ToolsModel()
        let settings = AppSettings()
        _tools = State(initialValue: tools)
        _settings = State(initialValue: settings)
        _app = State(initialValue: AppModel(tools: tools, settings: settings))
    }

    var body: some Scene {
        Window(AppInfo.name, id: "main") {
            MainView()
                .environment(app)
                .environment(tools)
                .environment(settings)
        }
        .defaultSize(width: 1080, height: 720)
        Settings {
            SettingsView()
                .environment(tools)
                .environment(app)
                .environment(settings)
        }
    }
}
