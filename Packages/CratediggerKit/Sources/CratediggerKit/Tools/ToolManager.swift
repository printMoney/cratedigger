import Foundation

/// Progress of an install, for the onboarding screen and `cdctl tools install`.
public enum ToolInstallEvent: Sendable, Equatable {
    case resolving(ToolKind)
    case downloading(ToolKind, received: Int64, expected: Int64?)
    case verifying(ToolKind)
    case installing(ToolKind)
    case installed(ToolKind, version: String)
    case failed(ToolKind, message: String)

    public var kind: ToolKind {
        switch self {
        case let .resolving(kind), let .downloading(kind, _, _), let .verifying(kind), let .installing(kind),
             let .installed(kind, _), let .failed(kind, _): kind
        }
    }
}

public enum ToolError: Error, Equatable, CustomStringConvertible {
    case checksumMismatch(ToolKind, expected: String, actual: String)
    case unpackFailed(ToolKind, String)
    case executableMissing(ToolKind)
    case doesNotRun(ToolKind, String)
    case alreadyInstalling(ToolKind)
    case someFailed([String])

    public var description: String {
        switch self {
        case let .checksumMismatch(kind, _, _): localized("\(kind.displayName): the download didn't match its published checksum, so it wasn't installed.")
        case let .unpackFailed(kind, detail): localized("\(kind.displayName): couldn't unpack the download (\(detail)).")
        case let .executableMissing(kind): localized("\(kind.displayName): the download didn't contain the program.")
        case let .doesNotRun(kind, detail): localized("\(kind.displayName) doesn't start on this Mac (\(detail)).")
        case let .alreadyInstalling(kind): localized("\(kind.displayName) is already being installed.")
        case let .someFailed(messages): messages.joined(separator: "\n")
        }
    }
}

/// One tool as the app sees it right now.
public struct ToolStatus: Sendable, Equatable, Identifiable {
    public var kind: ToolKind
    public var path: String
    /// Version recorded at install (managed) or reported by the tool (Homebrew).
    public var version: String?
    /// The tool answered `--version`.
    public var runs: Bool
    /// "ok", "not installed", "exit 1", "timed out" …
    public var detail: String
    public var id: ToolKind { kind }
}

public struct ToolUpdate: Sendable, Equatable {
    public var kind: ToolKind
    public var installedVersion: String?
    public var release: ToolRelease
}

/// Installs, verifies and updates yt-dlp, FFmpeg, FFprobe and Deno in the app's
/// tools folder (SPEC §12). Every download is checked against its published SHA-256,
/// unpacked with `ditto`, test-run from a staging folder and only then swapped in.
public actor ToolManager {
    public nonisolated let paths: AppPaths
    let client: any HTTPClient
    let now: @Sendable () -> Date
    private var inProgress: Set<ToolKind> = []

    /// Updates are looked for at most this often (SPEC §12: once a day).
    public static let updateInterval: TimeInterval = 24 * 60 * 60

    public init(paths: AppPaths = .standard(), client: any HTTPClient = URLSessionHTTPClient(),
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.paths = paths
        self.client = client
        self.now = now
    }

    public nonisolated func toolPaths(_ location: ToolLocation = .managed) -> ToolPaths {
        location == .homebrew ? .homebrew : .managed(in: paths.tools)
    }

    public func manifest() -> ToolManifest {
        ToolManifest.load(from: paths.manifestFile)
    }

    public func setChannel(_ channel: UpdateChannel) throws {
        var manifest = manifest()
        guard manifest.channel != channel else { return }
        manifest.channel = channel
        manifest.lastUpdateCheck = nil
        try manifest.save(to: paths.manifestFile)
    }

    /// Tools that still need installing (no record, or the program is gone).
    public func missingTools() -> [ToolKind] {
        let manifest = manifest()
        return ToolKind.allCases.filter { kind in
            manifest[kind] == nil || !FileManager.default.isExecutableFile(atPath: kind.executable(in: paths.tools).path)
        }
    }

    /// Runs `--version` for every tool (about half a second in all).
    public func status(location: ToolLocation = .managed) async -> [ToolStatus] {
        let manifest = manifest()
        let tools = toolPaths(location)
        var result: [ToolStatus] = []
        for kind in ToolKind.allCases {
            let path = tools.path(for: kind)
            let check = await Self.check(kind, at: URL(filePath: path), repair: false)
            let version = location == .managed ? (manifest[kind]?.version ?? check.version) : check.version
            result.append(ToolStatus(kind: kind, path: path, version: check.version == nil ? nil : version,
                                     runs: check.version != nil, detail: check.detail))
        }
        return result
    }

    // MARK: - Install

    public func latestReleases(_ kinds: [ToolKind] = ToolKind.allCases, channel: UpdateChannel? = nil) async throws -> [ToolRelease] {
        let channel = channel ?? manifest().channel
        var releases: [ToolRelease] = []
        for kind in kinds {
            releases.append(try await ToolSources.latest(kind, channel: channel, client: client))
        }
        return releases
    }

    /// Download sizes from the HTTP headers (onboarding shows them before installing).
    public func downloadSizes(of releases: [ToolRelease]) async -> [ToolKind: Int64] {
        var sizes: [ToolKind: Int64] = [:]
        for release in releases {
            if let size = try? await client.contentLength(of: release.downloadURL) { sizes[release.kind] = size }
        }
        return sizes
    }

    /// Installs the latest version of each tool; keeps going after a failure and
    /// reports all failures at the end. Returns the installed versions.
    @discardableResult
    public func install(_ kinds: [ToolKind] = ToolKind.allCases, channel: UpdateChannel? = nil,
                        progress: @escaping @Sendable (ToolInstallEvent) -> Void = { _ in }) async throws -> [ToolKind: String] {
        if let channel { try setChannel(channel) }
        var releases: [ToolRelease] = []
        var failures: [String] = []
        for kind in kinds {
            progress(.resolving(kind))
            do {
                releases.append(try await ToolSources.latest(kind, channel: manifest().channel, client: client))
            } catch {
                progress(.failed(kind, message: "\(error)"))
                failures.append("\(kind.displayName): \(error)")
            }
        }
        let installed = try await install(releases: releases, progress: progress, failures: failures)
        return installed
    }

    @discardableResult
    public func install(releases: [ToolRelease], progress: @escaping @Sendable (ToolInstallEvent) -> Void = { _ in },
                        failures earlier: [String] = []) async throws -> [ToolKind: String] {
        var installed: [ToolKind: String] = [:]
        var failures = earlier
        for release in releases {
            try Task.checkCancellation()
            do {
                installed[release.kind] = try await installOne(release, progress: progress)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                progress(.failed(release.kind, message: "\(error)"))
                failures.append("\(error)")
            }
        }
        if !failures.isEmpty { throw ToolError.someFailed(failures) }
        return installed
    }

    func installOne(_ release: ToolRelease, progress: @escaping @Sendable (ToolInstallEvent) -> Void) async throws -> String {
        let kind = release.kind
        guard !inProgress.contains(kind) else { throw ToolError.alreadyInstalling(kind) }
        inProgress.insert(kind)
        defer { inProgress.remove(kind) }

        let fm = FileManager.default
        let staging = paths.tools.appending(path: ".staging/\(kind.rawValue)", directoryHint: .isDirectory)
        // A partial download of the same file survives a failed attempt and is resumed.
        let marker = staging.appending(path: "source.txt")
        if (try? String(contentsOf: marker, encoding: .utf8)) != release.downloadURL.absoluteString {
            try? fm.removeItem(at: staging)
        }
        try? fm.removeItem(at: staging.appending(path: "unpacked"))
        try? fm.removeItem(at: staging.appending(path: "previous"))
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try release.downloadURL.absoluteString.write(to: marker, atomically: true, encoding: .utf8)
        var succeeded = false
        defer { if succeeded { try? fm.removeItem(at: staging) } }

        // 1. Download and verify; a bad resumed file is fetched once more from scratch.
        let asset = staging.appending(path: release.downloadURL.lastPathComponent)
        // A complete file from an earlier attempt (the install stopped after downloading)
        // is used as it is: asking the server for more of it gets HTTP 416 (M3 review).
        let alreadyComplete = fm.fileExists(atPath: asset.path) && (try? Checksums.sha256(of: asset)) == release.sha256
        for attempt in 1...2 where !alreadyComplete {
            progress(.downloading(kind, received: 0, expected: nil))
            try await client.download(from: release.downloadURL, to: asset) { received, expected in
                progress(.downloading(kind, received: received, expected: expected))
            }
            progress(.verifying(kind))
            let actual = try Checksums.sha256(of: asset)
            if actual == release.sha256 { break }
            try? fm.removeItem(at: asset)
            if attempt == 2 { throw ToolError.checksumMismatch(kind, expected: release.sha256, actual: actual) }
        }
        let bytes = ((try? fm.attributesOfItem(atPath: asset.path))?[.size] as? NSNumber)?.int64Value

        // 2. Unpack, find the program, make it runnable.
        progress(.installing(kind))
        let unpacked = staging.appending(path: "unpacked", directoryHint: .isDirectory)
        let ditto = try await ProcessRunner.run(URL(filePath: "/usr/bin/ditto"), arguments: ["-x", "-k", asset.path, unpacked.path])
        guard ditto.succeeded else { throw ToolError.unpackFailed(kind, ditto.errorOutput.trimmingCharacters(in: .whitespacesAndNewlines)) }
        guard let executable = Self.find(kind.executableNameInArchive, in: unpacked) else { throw ToolError.executableMissing(kind) }
        // yt-dlp's zip build is a folder (program + _internal/); the others are one file.
        let piece = kind == .ytDlp ? executable.deletingLastPathComponent() : executable
        _ = try? await ProcessRunner.run(URL(filePath: "/usr/bin/xattr"), arguments: ["-dr", "com.apple.quarantine", piece.path])
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: executable.path)

        // 3. Test-run before touching the working copy.
        let check = await Self.check(kind, at: executable, repair: true)
        guard check.version != nil else { throw ToolError.doesNotRun(kind, check.detail) }

        // 4. Swap in, then record it.
        try fm.createDirectory(at: paths.tools, withIntermediateDirectories: true)
        if kind == .ytDlp {
            try installVersionedYtDlp(piece, version: release.version)
        } else {
            // One-file tools: running copies keep their open file, so a rename is safe
            // (the old copy is put back if the move fails).
            let target = kind.installLocation(in: paths.tools)
            let previous = staging.appending(path: "previous")
            let hadPrevious = fm.fileExists(atPath: target.path)
            if hadPrevious { try fm.moveItem(at: target, to: previous) }
            do {
                try fm.moveItem(at: piece, to: target)
            } catch {
                if hadPrevious { try? fm.moveItem(at: previous, to: target) }
                throw error
            }
        }
        var manifest = manifest()
        manifest[kind] = ToolManifest.Entry(version: release.version, sha256: release.sha256, installedAt: now(),
                                            source: release.downloadURL, bytes: bytes)
        try manifest.save(to: paths.manifestFile)
        succeeded = true
        progress(.installed(kind, version: release.version))
        return release.version
    }

    var ytDlpVersions: URL { paths.tools.appending(path: "yt-dlp-versions", directoryHint: .isDirectory) }

    /// yt-dlp's zip build keeps loading files from `_internal/` while it runs and quits
    /// when its folder is moved or deleted (verified). So each version gets its own
    /// folder and `tools/yt-dlp` is a symlink switched in one step; running downloads
    /// keep their folder until `removeUnusedVersions()` runs at the next launch.
    func installVersionedYtDlp(_ folder: URL, version: String) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: ytDlpVersions, withIntermediateDirectories: true)
        let base = version.replacingOccurrences(of: "/", with: "_")
        var name = base
        var counter = 1
        while fm.fileExists(atPath: ytDlpVersions.appending(path: name).path) {
            counter += 1
            name = "\(base)-\(counter)"
        }
        try fm.moveItem(at: folder, to: ytDlpVersions.appending(path: name))
        let link = ToolKind.ytDlp.installLocation(in: paths.tools)
        // Installs before this change kept a real folder here: move it aside once.
        if (try? fm.destinationOfSymbolicLink(atPath: link.path)) == nil, fm.fileExists(atPath: link.path) {
            try fm.moveItem(at: link, to: ytDlpVersions.appending(path: "legacy-\(Int(now().timeIntervalSince1970))"))
        }
        let temporary = paths.tools.appending(path: ".yt-dlp-link")
        try? fm.removeItem(at: temporary)
        try fm.createSymbolicLink(atPath: temporary.path, withDestinationPath: "yt-dlp-versions/\(name)")
        guard rename(temporary.path, link.path) == 0 else { throw CocoaError(.fileWriteUnknown) }
    }

    /// Deletes yt-dlp versions the symlink no longer points to. Call only while no
    /// download runs (the app does it at launch).
    public func removeUnusedVersions() {
        let fm = FileManager.default
        let current = (try? fm.destinationOfSymbolicLink(atPath: ToolKind.ytDlp.installLocation(in: paths.tools).path))
            .map { URL(filePath: $0).lastPathComponent }
        for child in (try? fm.contentsOfDirectory(atPath: ytDlpVersions.path)) ?? [] where child != current {
            try? fm.removeItem(at: ytDlpVersions.appending(path: child))
        }
    }

    // MARK: - Updates

    public struct UpdateCheck: Sendable, Equatable {
        public var updates: [ToolUpdate]
        /// Tools whose latest version couldn't be looked up this time.
        public var failures: [ToolKind: String]
        /// False when skipped because the tools were checked less than a day ago.
        public var performed: Bool
    }

    /// Newer versions than the installed ones, looked up tool by tool (one unreachable
    /// server doesn't hide a yt-dlp update). Without `force`, at most once a day after
    /// `recordUpdateCheck()`; callers record only once updates are installed, so a
    /// failed update is tried again at the next launch.
    public func checkForUpdates(force: Bool = false) async -> UpdateCheck {
        let manifest = manifest()
        let current = now()
        // A check "in the future" (the clock was wrong) counts as stale.
        if !force, let last = manifest.lastUpdateCheck, last <= current, current.timeIntervalSince(last) < Self.updateInterval {
            return UpdateCheck(updates: [], failures: [:], performed: false)
        }
        var updates: [ToolUpdate] = []
        var failures: [ToolKind: String] = [:]
        for kind in ToolKind.allCases {
            do {
                let release = try await ToolSources.latest(kind, channel: manifest.channel, client: client)
                if manifest[kind]?.version != release.version {
                    updates.append(ToolUpdate(kind: kind, installedVersion: manifest[kind]?.version, release: release))
                }
            } catch {
                failures[kind] = "\(error)"
            }
        }
        return UpdateCheck(updates: updates, failures: failures, performed: true)
    }

    /// The tools are current: the next automatic check waits a day.
    public func recordUpdateCheck() throws {
        var manifest = manifest()
        manifest.lastUpdateCheck = now()
        try manifest.save(to: paths.manifestFile)
    }

    // MARK: - Checks

    /// Runs the tool's version command. With `repair`, a program macOS killed (bad or
    /// missing signature) gets its quarantine flag cleared and an ad-hoc signature, then
    /// one more try (SPEC §12).
    public static func check(_ kind: ToolKind, at executable: URL, repair: Bool) async -> (version: String?, detail: String) {
        guard FileManager.default.isExecutableFile(atPath: executable.path) else { return (nil, "not installed") }
        var result = try? await ProcessRunner.run(executable, arguments: kind.versionArguments)
        // Only a SIGKILL from macOS (rejected signature) is repaired: re-signing a program
        // that crashed or was slow would replace its publisher's signature for nothing.
        if repair, let failed = result, failed.signal == SIGKILL, !failed.timedOut {
            let folder = kind == .ytDlp ? executable.deletingLastPathComponent() : executable
            _ = try? await ProcessRunner.run(URL(filePath: "/usr/bin/xattr"), arguments: ["-dr", "com.apple.quarantine", folder.path])
            _ = try? await ProcessRunner.run(URL(filePath: "/usr/bin/codesign"), arguments: ["--force", "--sign", "-", executable.path])
            result = try? await ProcessRunner.run(executable, arguments: kind.versionArguments)
        }
        guard let result else { return (nil, "could not start") }
        guard result.succeeded else {
            if result.timedOut { return (nil, "timed out") }
            if result.signal == SIGKILL { return (nil, "stopped by macOS") }
            if let signal = result.signal { return (nil, "crashed (signal \(signal))") }
            let reason = result.errorOutput.split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
            return (nil, "exit \(result.status)" + (reason.isEmpty ? "" : ": \(reason)"))
        }
        guard let version = kind.version(fromOutput: result.output) else { return (nil, "unexpected output") }
        return (version, "ok")
    }

    /// The program inside an unpacked zip: at the top or one folder down.
    static func find(_ name: String, in folder: URL) -> URL? {
        let fm = FileManager.default
        let top = folder.appending(path: name)
        if fm.fileExists(atPath: top.path) { return top }
        let children = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        for child in children where (try? child.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
            let nested = child.appending(path: name)
            if fm.fileExists(atPath: nested.path) { return nested }
        }
        return nil
    }
}
