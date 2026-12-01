import Foundation

/// Every folder the app reads or writes. Tests and smoke runs set `CRATEDIGGER_HOME`
/// so nothing touches the user's real Library, Music or Movies folders.
public struct AppPaths: Sendable, Hashable {
    public var applicationSupport: URL
    public var tools: URL
    public var caches: URL
    /// Root of the per-job temp folders (`-P temp:`); Settings ▸ Advanced can move it.
    public var partialFiles: URL
    /// One log file per listed job (Settings ▸ Advanced ▸ Open Logs Folder).
    public var logs: URL
    public var presets: URL
    public var musicFolder: URL
    public var moviesFolder: URL

    /// Folder for one job's partial files (`-P temp:`), deleted on cancel unless kept.
    public func partialFolder(forJob id: UUID) -> URL {
        partialFiles.appending(path: id.uuidString, directoryHint: .isDirectory)
    }

    public var manifestFile: URL { tools.appending(path: "manifest.json") }
    /// Held by the one running Cratedigger that uses these folders.
    public var instanceLock: URL { applicationSupport.appending(path: "instance.lock") }

    /// A test home that may be emptied before a run: a folder of its own with "smoke" in its
    /// name, never the user's home or anything above it.
    public static func isDisposableHome(_ path: String, userHome: URL = FileManager.default.homeDirectoryForCurrentUser) -> Bool {
        guard path.hasPrefix("/") else { return false }
        let root = URL(filePath: path, directoryHint: .isDirectory).standardizedFileURL.resolvingSymlinksInPath()
        let home = userHome.standardizedFileURL.resolvingSymlinksInPath()
        return root.lastPathComponent.contains("smoke") && root.pathComponents.count > 4
            && !home.path.hasPrefix(root.path) && root.deletingLastPathComponent() != home
    }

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
        let caches = library.appending(path: "Caches/\(AppInfo.bundleIdentifier)", directoryHint: .isDirectory)
        return AppPaths(
            applicationSupport: support,
            tools: support.appending(path: "tools", directoryHint: .isDirectory),
            caches: caches,
            partialFiles: caches.appending(path: "partial", directoryHint: .isDirectory),
            logs: library.appending(path: "Logs/\(AppInfo.name)", directoryHint: .isDirectory),
            presets: support.appending(path: "Presets", directoryHint: .isDirectory),
            musicFolder: home.appending(path: "Music/\(AppInfo.name)", directoryHint: .isDirectory),
            moviesFolder: home.appending(path: "Movies/\(AppInfo.name)", directoryHint: .isDirectory)
        )
    }

    /// Everything below one root folder (tests, smoke runs, a fresh-install check).
    public static func rooted(at root: URL) -> AppPaths {
        let support = root.appending(path: "Application Support", directoryHint: .isDirectory)
        let caches = root.appending(path: "Caches", directoryHint: .isDirectory)
        return AppPaths(
            applicationSupport: support,
            tools: support.appending(path: "tools", directoryHint: .isDirectory),
            caches: caches,
            partialFiles: caches.appending(path: "partial", directoryHint: .isDirectory),
            logs: root.appending(path: "Logs", directoryHint: .isDirectory),
            presets: support.appending(path: "Presets", directoryHint: .isDirectory),
            musicFolder: root.appending(path: "Music", directoryHint: .isDirectory),
            moviesFolder: root.appending(path: "Movies", directoryHint: .isDirectory)
        )
    }
}
