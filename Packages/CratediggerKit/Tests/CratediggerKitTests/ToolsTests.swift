import Foundation
import Testing
@testable import CratediggerKit

/// Serves canned redirects, texts and local files instead of the network.
struct FakeHTTPClient: HTTPClient {
    var redirects: [URL: URL] = [:]
    var texts: [URL: String] = [:]
    var files: [URL: URL] = [:]

    func redirectLocation(of url: URL) async throws -> URL? { redirects[url] }

    func data(from url: URL) async throws -> Data {
        if let text = texts[url] { return Data(text.utf8) }
        if let file = files[url] { return try Data(contentsOf: file) }
        throw HTTPError.status(404, url)
    }

    func download(from url: URL, to destination: URL, progress: @escaping @Sendable (Int64, Int64?) -> Void) async throws {
        guard let file = files[url] else { throw HTTPError.status(404, url) }
        let data = try Data(contentsOf: file)
        progress(0, Int64(data.count))
        try data.write(to: destination)
        progress(Int64(data.count), Int64(data.count))
    }

    func contentLength(of url: URL) async throws -> Int64? {
        guard let file = files[url] else { return nil }
        return ((try FileManager.default.attributesOfItem(atPath: file.path))[.size] as? NSNumber)?.int64Value
    }
}

/// Fake tools (shell scripts that print a real tool's version line), zipped like the real downloads.
struct FakeToolServer {
    let folder: URL
    var client = FakeHTTPClient()

    static let ytDlpLatest = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest")!
    static let denoLatest = URL(string: "https://github.com/denoland/deno/releases/latest")!

    init(ytDlpVersion: String = "2026.10.26", ffmpegVersion: String = "9.1", denoVersion: String = "2.9.8",
         brokenChecksum: ToolKind? = nil, failingTool: ToolKind? = nil) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/tools-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        func zip(_ kind: ToolKind, line: String) throws -> (URL, String) {
            let source = folder.appending(path: "src-\(kind.rawValue)", directoryHint: .isDirectory)
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            let script = kind == failingTool ? "#!/bin/sh\necho broken >&2\nexit 3\n" : "#!/bin/sh\necho '\(line)'\n"
            let program = source.appending(path: kind.executableNameInArchive)
            try script.write(to: program, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
            if kind == .ytDlp {
                let runtime = source.appending(path: "_internal", directoryHint: .isDirectory)
                try FileManager.default.createDirectory(at: runtime, withIntermediateDirectories: true)
                try "runtime".write(to: runtime.appending(path: "Python"), atomically: true, encoding: .utf8)
            }
            let archive = folder.appending(path: "\(kind.rawValue).zip")
            let process = Process()
            process.executableURL = URL(filePath: "/usr/bin/ditto")
            process.arguments = ["-c", "-k", source.path, archive.path]
            try process.run()
            process.waitUntilExit()
            let sha = kind == brokenChecksum ? String(repeating: "0", count: 64) : try Checksums.sha256(of: archive)
            return (archive, sha)
        }

        let ytTag = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/tag/\(ytDlpVersion)")!
        client.redirects[Self.ytDlpLatest] = ytTag
        let ytBase = "https://github.com/yt-dlp/yt-dlp/releases/download/\(ytDlpVersion)/"
        let (ytZip, ytSha) = try zip(.ytDlp, line: ytDlpVersion)
        client.files[URL(string: ytBase + "yt-dlp_macos.zip")!] = ytZip
        client.texts[URL(string: ytBase + "SHA2-256SUMS")!] = "\(String(repeating: "a", count: 64))  yt-dlp_macos\n\(ytSha)  yt-dlp_macos.zip\n"

        for kind in [ToolKind.ffmpeg, .ffprobe] {
            let location = URL(string: "https://ffmpeg.martin-riedl.de/download/macos/arm64/1795207104_\(ffmpegVersion)/\(kind.rawValue).zip")!
            client.redirects[ToolSources.martinRiedlLatest(kind)] = location
            let (archive, sha) = try zip(kind, line: "\(kind.rawValue) version \(ffmpegVersion)-https://www.martin-riedl.de Copyright (c) 2000-2026")
            client.files[location] = archive
            client.texts[URL(string: location.absoluteString + ".sha256")!] = "\(sha)  \(kind.rawValue).zip\n"
        }

        client.redirects[Self.denoLatest] = URL(string: "https://github.com/denoland/deno/releases/tag/v\(denoVersion)")!
        let denoAsset = URL(string: "https://github.com/denoland/deno/releases/download/v\(denoVersion)/deno-aarch64-apple-darwin.zip")!
        let (denoZip, denoSha) = try zip(.deno, line: "deno \(denoVersion) (stable, release, aarch64-apple-darwin)")
        client.files[denoAsset] = denoZip
        client.texts[URL(string: denoAsset.absoluteString + ".sha256sum")!] = "\(denoSha)  deno-aarch64-apple-darwin.zip\n"
    }
}

func freshPaths() throws -> AppPaths {
    let root = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/home-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    return .rooted(at: root)
}

/// Collects install events from the manager's background callbacks.
final class EventLog: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [ToolInstallEvent] = []
    func append(_ event: ToolInstallEvent) { lock.withLock { stored.append(event) } }
    var events: [ToolInstallEvent] { lock.withLock { stored } }
}

@Suite("ToolSources")
struct ToolSourcesTests {
    @Test func parsesReleaseLinksAndChecksumFiles() {
        #expect(ToolSources.releaseTag(from: URL(string: "https://github.com/yt-dlp/yt-dlp/releases/tag/2026.10.26")!) == "2026.10.26")
        #expect(ToolSources.releaseTag(from: URL(string: "https://github.com/yt-dlp/yt-dlp/releases")!) == nil)
        #expect(ToolSources.martinRiedlVersion(from: URL(string: "https://ffmpeg.martin-riedl.de/download/macos/arm64/1795207104_9.1/ffmpeg.zip")!) == "9.1")
        #expect(ToolSources.martinRiedlVersion(from: URL(string: "https://ffmpeg.martin-riedl.de/download/ffmpeg.zip")!) == nil)
        let sums = """
        0f922c15ccc0b83eefa1c8bc9104e434318c4bf16e408e1ee93b7745a6efe0aa  yt-dlp_macos
        20D98FA608998EFF87D1D35A6E9FB65E4B874639A6CC89ADDC19DA3BECDE3EF1 *yt-dlp_macos.zip
        1234  short.zip
        """
        #expect(ToolSources.checksum(for: "yt-dlp_macos.zip", in: sums) == "20d98fa608998eff87d1d35a6e9fb65e4b874639a6cc89addc19da3becde3ef1")
        #expect(ToolSources.checksum(for: "yt-dlp_macos", in: sums) == "0f922c15ccc0b83eefa1c8bc9104e434318c4bf16e408e1ee93b7745a6efe0aa")
        #expect(ToolSources.checksum(for: "short.zip", in: sums) == nil)
        #expect(ToolSources.checksum(for: "missing.zip", in: sums) == nil)
    }

    @Test func resolvesEveryToolFromRedirectsAndChecksums() async throws {
        let server = try FakeToolServer()
        let yt = try await ToolSources.latest(.ytDlp, client: server.client)
        #expect(yt.version == "2026.10.26")
        #expect(yt.downloadURL.absoluteString == "https://github.com/yt-dlp/yt-dlp/releases/download/2026.10.26/yt-dlp_macos.zip")
        #expect(yt.sha256.count == 64 && yt.sha256 != String(repeating: "a", count: 64))
        let ffprobe = try await ToolSources.latest(.ffprobe, client: server.client)
        #expect(ffprobe.version == "9.1" && ffprobe.downloadURL.lastPathComponent == "ffprobe.zip")
        let deno = try await ToolSources.latest(.deno, client: server.client)
        #expect(deno.version == "2.9.8")
        // Nightly comes from its own repository.
        await #expect(throws: HTTPError.noRedirect(URL(string: "https://github.com/yt-dlp/yt-dlp-nightly-builds/releases/latest")!)) {
            try await ToolSources.latest(.ytDlp, channel: .nightly, client: server.client)
        }
    }

    @Test func readsVersionsFromToolOutput() {
        #expect(ToolKind.ytDlp.version(fromOutput: "2026.10.26\n") == "2026.10.26")
        #expect(ToolKind.ffmpeg.version(fromOutput: "ffmpeg version 9.1-https://www.martin-riedl.de Copyright (c) 2000-2026 the FFmpeg developers\nbuilt with …") == "9.1")
        #expect(ToolKind.ffprobe.version(fromOutput: "ffprobe version 9.0.2 Copyright (c) 2007-2026 the FFmpeg developers") == "9.0.2")
        #expect(ToolKind.deno.version(fromOutput: "deno 2.9.8 (stable, release, aarch64-apple-darwin)\nv8 15.0.245.2-rusty") == "2.9.8")
        #expect(ToolKind.deno.version(fromOutput: "something else") == nil)
        #expect(ToolKind.ffmpeg.version(fromOutput: "") == nil)
    }

    @Test func checksumsAndToolPaths() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/abc-\(UUID().uuidString).txt")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("abc".utf8).write(to: file)
        #expect(try Checksums.sha256(of: file) == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
        let tools = ToolPaths.managed(in: URL(filePath: "/T/tools", directoryHint: .isDirectory))
        #expect(tools.ytDlp == "/T/tools/yt-dlp/yt-dlp_macos")
        #expect(tools.ffmpeg == "/T/tools/ffmpeg" && tools.deno == "/T/tools/deno")
        #expect(ToolPaths.homebrew.path(for: .ffprobe) == "/opt/homebrew/bin/ffprobe")
    }
}

@Suite("ToolManager")
struct ToolManagerTests {
    @Test func installsEveryToolIntoAFreshFolder() async throws {
        let server = try FakeToolServer()
        let paths = try freshPaths()
        let manager = ToolManager(paths: paths, client: server.client)
        #expect(await manager.missingTools() == ToolKind.allCases)
        let log = EventLog()
        let versions = try await manager.install { log.append($0) }
        #expect(versions == [.ytDlp: "2026.10.26", .ffmpeg: "9.1", .ffprobe: "9.1", .deno: "2.9.8"])
        #expect(await manager.missingTools().isEmpty)
        #expect(FileManager.default.fileExists(atPath: paths.tools.appending(path: "yt-dlp/_internal/Python").path))
        let installed = log.events.compactMap { if case let .installed(kind, version) = $0 { "\(kind.rawValue) \(version)" } else { nil } }
        #expect(installed == ["yt-dlp 2026.10.26", "ffmpeg 9.1", "ffprobe 9.1", "deno 2.9.8"])

        let status = await manager.status()
        #expect(status.allSatisfy { $0.runs && $0.detail == "ok" })
        #expect(status.map(\.version) == ["2026.10.26", "9.1", "9.1", "2.9.8"])
        let manifest = await manager.manifest()
        #expect(manifest[.ffmpeg]?.source.absoluteString == "https://ffmpeg.martin-riedl.de/download/macos/arm64/1795207104_9.1/ffmpeg.zip")
        #expect(manifest[.deno]?.sha256.count == 64)
        // Nothing is left behind in the staging area.
        #expect(!FileManager.default.fileExists(atPath: paths.tools.appending(path: ".staging/deno").path))
    }

    @Test func badChecksumKeepsTheWorkingVersion() async throws {
        let paths = try freshPaths()
        try await ToolManager(paths: paths, client: try FakeToolServer().client).install()
        // A newer FFmpeg whose download doesn't match its checksum.
        let bad = try FakeToolServer(ffmpegVersion: "9.2", brokenChecksum: .ffmpeg)
        let manager = ToolManager(paths: paths, client: bad.client)
        let log = EventLog()
        await #expect(throws: ToolError.self) { try await manager.install([.ffmpeg, .deno]) { log.append($0) } }
        #expect(log.events.contains { if case .failed(.ffmpeg, _) = $0 { true } else { false } })
        #expect(log.events.contains(.installed(.deno, version: "2.9.8")))
        #expect(await manager.manifest()[.ffmpeg]?.version == "9.1")
        #expect(await ToolManager.check(.ffmpeg, at: ToolKind.ffmpeg.executable(in: paths.tools), repair: false).version == "9.1")
    }

    @Test func programThatDoesNotRunIsNotInstalled() async throws {
        let paths = try freshPaths()
        let manager = ToolManager(paths: paths, client: try FakeToolServer(failingTool: .deno).client)
        do {
            try await manager.install([.deno])
            Issue.record("install should fail")
        } catch let error as ToolError {
            #expect("\(error)".contains("Deno doesn't start on this Mac (exit 3: broken)"))
        }
        #expect(!FileManager.default.fileExists(atPath: ToolKind.deno.executable(in: paths.tools).path))
        #expect(await manager.missingTools() == ToolKind.allCases)
    }

    @Test func updatesAreCheckedAtMostOnceADay() async throws {
        let paths = try freshPaths()
        let clock = TestClock()
        try await ToolManager(paths: paths, client: try FakeToolServer().client, now: clock.now).install()
        let newer = try FakeToolServer(ytDlpVersion: "2026.12.01")
        let manager = ToolManager(paths: paths, client: newer.client, now: clock.now)
        let first = await manager.checkForUpdates()
        #expect(first.performed && first.failures.isEmpty)
        #expect(first.updates.map(\.kind) == [.ytDlp])
        #expect(first.updates.first?.installedVersion == "2026.10.26" && first.updates.first?.release.version == "2026.12.01")
        // Nothing is recorded until the update is in: a failed update is looked for again.
        #expect(await manager.checkForUpdates().performed)
        try await manager.install([.ytDlp])
        try await manager.recordUpdateCheck()
        clock.advance(by: 3600)
        #expect(await manager.checkForUpdates().performed == false)
        #expect(await manager.checkForUpdates(force: true).updates.isEmpty)
        clock.advance(by: ToolManager.updateInterval + 1)
        #expect(await manager.checkForUpdates().performed)
        // Switching channel forgets the last check.
        try await manager.setChannel(.nightly)
        #expect(await manager.manifest().lastUpdateCheck == nil)
    }

    /// M2 review: one unreachable server used to hide every update, yt-dlp's included.
    @Test func oneFailingLookupDoesNotHideOtherUpdates() async throws {
        let paths = try freshPaths()
        try await ToolManager(paths: paths, client: try FakeToolServer().client).install()
        var newer = try FakeToolServer(ytDlpVersion: "2026.12.01")
        newer.client.redirects[FakeToolServer.denoLatest] = nil
        let check = await ToolManager(paths: paths, client: newer.client).checkForUpdates(force: true)
        #expect(check.updates.map(\.kind) == [.ytDlp])
        #expect(check.failures.keys.sorted { $0.rawValue < $1.rawValue } == [.deno])
    }

    /// M2 review: a check stamped "in the future" (wrong clock) must not block updates.
    @Test func checkDateInTheFutureIsStale() async throws {
        let paths = try freshPaths()
        let clock = TestClock()
        let manager = ToolManager(paths: paths, client: try FakeToolServer().client, now: clock.now)
        try await manager.install()
        clock.advance(by: 365 * 24 * 3600)
        try await manager.recordUpdateCheck()
        clock.advance(by: -365 * 24 * 3600 + 3 * 24 * 3600)
        #expect(await manager.checkForUpdates().performed)
    }

    /// M2 review: replacing yt-dlp's folder killed running downloads. Each version now
    /// has its own folder behind a symlink; old ones go only when nothing runs.
    @Test func ytDlpVersionsLiveSideBySide() async throws {
        let paths = try freshPaths()
        try await ToolManager(paths: paths, client: try FakeToolServer().client).install([.ytDlp])
        let first = ToolKind.ytDlp.executable(in: paths.tools).resolvingSymlinksInPath()
        let manager = ToolManager(paths: paths, client: try FakeToolServer(ytDlpVersion: "2026.12.01").client)
        try await manager.install([.ytDlp])
        let link = ToolKind.ytDlp.installLocation(in: paths.tools)
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "yt-dlp-versions/2026.12.01")
        #expect(FileManager.default.isExecutableFile(atPath: first.path), "the old version stays for running downloads")
        #expect(await ToolManager.check(.ytDlp, at: ToolKind.ytDlp.executable(in: paths.tools), repair: false).version == "2026.12.01")
        // Same version again: a new folder, never the one in use.
        try await manager.install([.ytDlp])
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == "yt-dlp-versions/2026.12.01-2")
        await manager.removeUnusedVersions()
        let left = try FileManager.default.contentsOfDirectory(atPath: paths.tools.appending(path: "yt-dlp-versions").path)
        #expect(left == ["2026.12.01-2"])
        #expect(await manager.missingTools() == [.ffmpeg, .ffprobe, .deno])
    }

    /// M2 review: a failed attempt keeps its download so the next one can resume.
    @Test func failedInstallKeepsItsDownloadForTheNextTry() async throws {
        let paths = try freshPaths()
        let broken = ToolManager(paths: paths, client: try FakeToolServer(failingTool: .deno).client)
        await #expect(throws: ToolError.self) { try await broken.install([.deno]) }
        let staging = paths.tools.appending(path: ".staging/deno")
        #expect(FileManager.default.fileExists(atPath: staging.appending(path: "deno-aarch64-apple-darwin.zip").path))
        try await ToolManager(paths: paths, client: try FakeToolServer().client).install([.deno])
        #expect(!FileManager.default.fileExists(atPath: staging.path))
    }

    @Test func manifestIsTolerantAndRoundTrips() throws {
        let file = try freshPaths().manifestFile
        #expect(ToolManifest.load(from: file) == ToolManifest())
        var manifest = ToolManifest()
        manifest[.ytDlp] = .init(version: "2026.10.26", sha256: "ab", installedAt: Date(timeIntervalSince1970: 1_790_000_000),
                                 source: URL(string: "https://example.com/y.zip")!, bytes: 5)
        manifest.channel = .nightly
        try manifest.save(to: file)
        #expect(ToolManifest.load(from: file) == manifest)
        try Data(#"{"tools":{"yt-dlp":{"version":"1","sha256":"x","installedAt":"2026-01-01T00:00:00Z","source":"https://a.b/c"}},"future":true,"channel":"weekly"}"#.utf8).write(to: file)
        let tolerant = ToolManifest.load(from: file)
        #expect(tolerant[.ytDlp]?.version == "1")
        #expect(tolerant.channel == .stable)
        try Data("not json".utf8).write(to: file)
        #expect(ToolManifest.load(from: file) == ToolManifest())
        // M2 review: one unreadable entry must not drop the good ones.
        try Data(#"{"tools":{"yt-dlp":{"version":"1","sha256":"x","installedAt":"2026-01-01T00:00:00Z","source":"https://a.b/c"},"deno":{"version":"2","sha256":"y","installedAt":"2026-01-01T00:00:00Z","source":"https://a.b/d","bytes":"many"}}}"#.utf8).write(to: file)
        let partial = ToolManifest.load(from: file)
        #expect(partial[.ytDlp]?.version == "1" && partial[.deno] == nil)
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current = Date(timeIntervalSince1970: 1_795_000_000)
    var now: @Sendable () -> Date { { [self] in lock.withLock { current } } }
    func advance(by seconds: TimeInterval) { lock.withLock { current += seconds } }
}

@Suite("ProcessRunner")
struct ProcessRunnerTests {
    @Test func collectsOutputAndStatus() async throws {
        let echo = try await ProcessRunner.run(URL(filePath: "/bin/echo"), arguments: ["hello", "it's me"])
        #expect(echo.succeeded && echo.output == "hello it's me\n")
        let failing = try await ProcessRunner.run(URL(filePath: "/bin/sh"), arguments: ["-c", "echo oops >&2; exit 4"])
        #expect(failing.status == 4 && !failing.succeeded && failing.errorOutput == "oops\n")
    }

    @Test func timeoutStopsTheProgram() async throws {
        let start = Date()
        let result = try await ProcessRunner.run(URL(filePath: "/bin/sleep"), arguments: ["10"], timeout: .milliseconds(300))
        #expect(result.timedOut && result.killedBySignal && !result.succeeded)
        #expect(Date().timeIntervalSince(start) < 5)
    }

    @Test func missingProgramThrows() async {
        await #expect(throws: (any Error).self) {
            try await ProcessRunner.run(URL(filePath: "/nonexistent/tool"))
        }
    }
}

extension ToolManagerTests {
    /// A small program that prints a version, without a signature.
    private static func unsignedProgram() async throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/repair-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appending(path: "main.c")
        try "#include <stdio.h>\nint main(void) { puts(\"2026.10.26\"); return 0; }\n".write(to: source, atomically: true, encoding: .utf8)
        let program = folder.appending(path: "yt-dlp_macos")
        let compiled = try await ProcessRunner.run(URL(filePath: "/usr/bin/cc"), arguments: ["-o", program.path, source.path])
        try #require(compiled.succeeded, "cc failed: \(compiled.errorOutput)")
        let stripped = try await ProcessRunner.run(URL(filePath: "/usr/bin/codesign"), arguments: ["--remove-signature", program.path])
        try #require(stripped.succeeded)
        return program
    }

    /// Apple silicon kills unsigned programs at launch; virtual Macs with relaxed security
    /// (GitHub's test machines) run them, so there is nothing to repair.
    private static func macOSRefusesUnsignedPrograms() async throws -> Bool {
        try await !ProcessRunner.run(unsignedProgram()).succeeded
    }

    /// SPEC §12 recovery: a program macOS refuses (here: its signature was removed) is ad-hoc
    /// signed and runs on the second try.
    @Test(.enabled("This Mac runs unsigned programs.", { try await macOSRefusesUnsignedPrograms() }))
    func repairsAProgramMacOSRefusesToRun() async throws {
        let program = try await Self.unsignedProgram()
        let refused = await ToolManager.check(.ytDlp, at: program, repair: false)
        #expect(refused.version == nil)
        #expect(refused.detail == "stopped by macOS")
        let repaired = await ToolManager.check(.ytDlp, at: program, repair: true)
        #expect(repaired.version == "2026.10.26")
        #expect(repaired.detail == "ok")
    }

    /// M2 review: a crash is not a signature problem; the publisher's signature stays.
    @Test func crashingProgramIsNotResigned() async throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/crash-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let source = folder.appending(path: "main.c")
        try "#include <stdlib.h>\nint main(void) { abort(); }\n".write(to: source, atomically: true, encoding: .utf8)
        let program = folder.appending(path: "deno")
        let compiled = try await ProcessRunner.run(URL(filePath: "/usr/bin/cc"), arguments: ["-o", program.path, source.path])
        try #require(compiled.succeeded)
        func signature() async throws -> String {
            try await ProcessRunner.run(URL(filePath: "/usr/bin/codesign"), arguments: ["-dv", program.path]).errorOutput
                .split(whereSeparator: \.isNewline).first { $0.hasPrefix("CodeDirectory") }.map(String.init) ?? ""
        }
        let before = try await signature()
        let result = await ToolManager.check(.deno, at: program, repair: true)
        #expect(result.version == nil)
        #expect(result.detail == "crashed (signal \(SIGABRT))")
        #expect(try await signature() == before)
    }
}

@Suite("URLSessionHTTPClient")
struct HTTPClientTests {
    /// M2 review: URLSession can report a cancelled task as finished before `start`
    /// stored the continuation; the download then hung forever.
    @Test func completionBeforeStartStillResumes() async throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/early-\(UUID().uuidString)")
        let writer = FileWriter(destination: file, offset: 0) { _, _ in }
        let session = URLSession(configuration: .ephemeral)
        let task = session.dataTask(with: URL(string: "https://example.invalid/never")!)
        writer.urlSession(session, task: task, didCompleteWithError: URLError(.cancelled))
        await #expect(throws: URLError.self) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
                writer.start(continuation)
            }
        }
        session.invalidateAndCancel()
    }

    @Test func cancelledDownloadReturnsInsteadOfHanging() async {
        let file = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/cancel-\(UUID().uuidString)")
        let download = Task { try await URLSessionHTTPClient().download(from: URL(string: "https://example.invalid/x")!, to: file) { _, _ in } }
        download.cancel()
        await #expect(throws: (any Error).self) { try await download.value }
    }

    @Test func serverTroubleIsRetriedButMissingFilesAreNot() {
        let url = URL(string: "https://example.com/a.zip")!
        #expect(URLSessionHTTPClient.isTransient(HTTPError.status(503, url)))
        #expect(URLSessionHTTPClient.isTransient(HTTPError.status(429, url)))
        #expect(!URLSessionHTTPClient.isTransient(HTTPError.status(404, url)))
        #expect(URLSessionHTTPClient.isTransient(URLError(.timedOut)))
        #expect(!URLSessionHTTPClient.isTransient(URLError(.cancelled)))
        #expect(!URLSessionHTTPClient.isTransient(CancellationError()))
    }
}
