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
    @State private var tools = ToolsModel()

    var body: some Scene {
        Window(AppInfo.name, id: "main") {
            MainView()
                .environment(tools)
        }
        Settings {
            SettingsView()
                .environment(tools)
        }
    }
}
