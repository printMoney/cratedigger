import Foundation

/// Every folder the app reads or writes. Tests and smoke runs set `CRATEDIGGER_HOME`
/// so nothing touches the user's real Library, Music or Movies folders.
public struct AppPaths: Sendable, Hashable {
    public var applicationSupport: URL
    public var tools: URL
    public var caches: URL
    public var logs: URL
    public var presets: URL
    public var musicFolder: URL
    public var moviesFolder: URL

    /// Folder for one job's partial files (`-P temp:`), deleted on cancel.
    public func partialFolder(forJob id: UUID) -> URL {
        caches.appending(path: "partial", directoryHint: .isDirectory)
            .appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    public var manifestFile: URL { tools.appending(path: "manifest.json") }

    public static func standard(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AppPaths {
        if let root = environment["CRATEDIGGER_HOME"], !root.isEmpty {
            return rooted(at: URL(filePath: root, directoryHint: .isDirectory))
        }
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let library = home.appending(path: "Library", directoryHint: .isDirectory)
        let support = library.appending(path: "Application Support/\(AppInfo.name)", directoryHint: .isDirectory)
        return AppPaths(
            applicationSupport: support,
            tools: support.appending(path: "tools", directoryHint: .isDirectory),
            caches: library.appending(path: "Caches/\(AppInfo.bundleIdentifier)", directoryHint: .isDirectory),
            logs: library.appending(path: "Logs/\(AppInfo.name)", directoryHint: .isDirectory),
            presets: support.appending(path: "Presets", directoryHint: .isDirectory),
            musicFolder: home.appending(path: "Music/\(AppInfo.name)", directoryHint: .isDirectory),
            moviesFolder: home.appending(path: "Movies/\(AppInfo.name)", directoryHint: .isDirectory)
        )
    }

    /// Everything below one root folder (tests, smoke runs, a fresh-install check).
    public static func rooted(at root: URL) -> AppPaths {
        let support = root.appending(path: "Application Support", directoryHint: .isDirectory)
        return AppPaths(
            applicationSupport: support,
            tools: support.appending(path: "tools", directoryHint: .isDirectory),
            caches: root.appending(path: "Caches", directoryHint: .isDirectory),
            logs: root.appending(path: "Logs", directoryHint: .isDirectory),
            presets: support.appending(path: "Presets", directoryHint: .isDirectory),
            musicFolder: root.appending(path: "Music", directoryHint: .isDirectory),
            moviesFolder: root.appending(path: "Movies", directoryHint: .isDirectory)
        )
    }
}
