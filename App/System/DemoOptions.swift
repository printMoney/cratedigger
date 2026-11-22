import Foundation

/// DEBUG-only launch arguments that put the UI into a state for screenshots and
/// checks without clicking (see docs/PLAN.md, "Screenshots"). Release builds ignore them.
enum DemoOptions {
    #if DEBUG
    private static let arguments = Set(CommandLine.arguments)
    /// Starts the first-run install right away.
    static var autoInstall: Bool { arguments.contains("--demo-auto-install") }
    /// Opens the Settings window at launch.
    static var openSettings: Bool { arguments.contains("--demo-open-settings") }
    #else
    static let autoInstall = false
    static let openSettings = false
    #endif
}
