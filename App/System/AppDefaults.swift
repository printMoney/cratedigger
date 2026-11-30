import Foundation

extension UserDefaults {
    /// The app's preferences. With CRATEDIGGER_HOME (tests, screenshots) they live in a
    /// file inside that home, so nothing reads or changes the user's real settings.
    static let app: UserDefaults = {
        guard let home = ProcessInfo.processInfo.environment["CRATEDIGGER_HOME"], !home.isEmpty else { return .standard }
        let file = URL(filePath: home, directoryHint: .isDirectory).appending(path: "settings").absoluteURL.path
        guard let defaults = UserDefaults(suiteName: file) else {
            fatalError("No preferences file for the test home \(home)") // never fall back to the real ones
        }
        return defaults
    }()
}
