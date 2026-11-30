import CratediggerKit
import Foundation

/// SPEC §16 smoke scenarios with real downloads. Only runs inside CRATEDIGGER_HOME.
func smokeCommand(_ arguments: [String]) async -> Never {
    guard let home = ProcessInfo.processInfo.environment["CRATEDIGGER_HOME"], !home.isEmpty else {
        fail("cdctl smoke downloads real files: run it through scripts/smoke.sh, which sets CRATEDIGGER_HOME.")
    }
    // The run starts by deleting this home's Music, Movies, Caches and Logs folders.
    guard AppPaths.isDisposableHome(home) else {
        fail("cdctl smoke empties its home first, so CRATEDIGGER_HOME must be a folder of its own with “smoke” in its name.")
    }
    let parsed = ParsedArguments(arguments, valued: ["--only"])
    let only = Set((parsed.options["--only"] ?? "").split(separator: ",").map(String.init))
    let paths = AppPaths.standard()
    let started = Date()
    print("smoke home: \(home)")

    let manager = ToolManager(paths: paths)
    if !(await manager.missingTools()).isEmpty {
        let printer = ToolProgressPrinter()
        do { try await manager.install { printer.handle($0) } } catch { fail("tool install failed: \(error)") }
    }
    // Like the app with automatic updates (on by default): YouTube changes break older yt-dlp versions.
    let check = await manager.checkForUpdates(force: true)
    if !check.updates.isEmpty {
        print("updating " + check.updates.map { "\($0.kind.displayName) \($0.installedVersion ?? "?") → \($0.release.version)" }
            .joined(separator: ", "))
        let printer = ToolProgressPrinter()
        do { _ = try await manager.install(releases: check.updates.map(\.release)) { printer.handle($0) } } catch {
            fail("tool update failed: \(error)")
        }
    }
    for folder in [paths.musicFolder, paths.moviesFolder, paths.caches, paths.logs] { try? FileManager.default.removeItem(at: folder) }

    let smoke = Smoke(paths: paths, downloader: CLIDownloader(paths: paths))
    let video = "https://www.youtube.com/watch?v=BHcfpV8vUZU"
    let channel = ProcessInfo.processInfo.environment["SMOKE_CHANNEL_URL"] ?? Smoke.defaultChannel
    let all: [(String, () async -> Void)] = [
        ("1", { await smoke.audio("1 M4A", video, format: "m4a", ext: "m4a", codec: "aac", remuxFrom: "mp4a") }),
        ("2", { await smoke.audio("2 Original", video, format: "original", ext: "opus", codec: "opus", remuxFrom: "opus") }),
        ("3", { await smoke.audio("3 MP3", video, format: "mp3", ext: "mp3", codec: "mp3", remuxFrom: nil) }),
        ("3b", { await smoke.audio("3b ALAC (upstream bug guard)", video, format: "alac", ext: "m4a", codec: "alac", remuxFrom: nil) }),
        ("4", { await smoke.channelArchive(channel) }),
        ("5", { await smoke.playableVideo("https://www.youtube.com/watch?v=jHz9qwFClh4") }),
        ("6", { await smoke.friendlyError("https://example.com/this-is-not-a-video") }),
    ]
    for (id, scenario) in all where only.isEmpty || only.contains(id) {
        let begin = Date()
        await scenario()
        print(String(format: "     (%.0f s)", Date().timeIntervalSince(begin)))
    }
    let failed = smoke.results.filter { !$0.passed }
    print(String(format: "total %.0f s", Date().timeIntervalSince(started)))
    if failed.isEmpty {
        print("SMOKE OK")
        exit(0)
    }
    print("SMOKE FAILED (\(failed.count) of \(smoke.results.count) checks): " + failed.map(\.name).joined(separator: ", "))
    exit(1)
}

final class Smoke: @unchecked Sendable {
    /// SPEC's channel (@discodelicdiscosviajantes6959) changed its handle to
    /// @discodelic_discos_viajantes (the old one answers 404, 2026-11-22); the channel ID
    /// stays valid whatever the handle becomes.
    static let defaultChannel = "https://www.youtube.com/channel/UCJk0cZbeaEWsQqGGLwaxWGQ/videos"

    struct Result {
        var name: String
        var passed: Bool
    }

    let paths: AppPaths
    let downloader: CLIDownloader
    private(set) var results: [Result] = []
    var ffprobe: String { downloader.tools.ffprobe }

    init(paths: AppPaths, downloader: CLIDownloader) {
        self.paths = paths
        self.downloader = downloader
    }

    func check(_ name: String, _ passed: Bool, _ detail: String) {
        results.append(Result(name: name, passed: passed))
        print("\(passed ? "PASS" : "FAIL") \(name): \(detail)")
    }

    /// Plans a download into its own folder so scenarios never overwrite each other.
    func run(_ link: String, format: String, folder: String, options: DownloadOptions = DownloadOptions()) async -> (CLIDownloader.Plan?, DownloadJob?, String) {
        do {
            var plan = try await downloader.plan(link, formatName: format, options: options)
            if !plan.request.kind.isCollection {
                plan.request.destinationFolder = paths.musicFolder.deletingLastPathComponent()
                    .appending(path: plan.request.format.mode == .music ? "Music" : "Movies").appending(path: folder).path
            }
            let job = await downloader.download(plan)
            return (plan, job, job.map { summary($0) } ?? "no job")
        } catch {
            return (nil, nil, "\(error)")
        }
    }

    func audio(_ name: String, _ link: String, format: String, ext: String, codec: String, remuxFrom: String?) async {
        print("== \(name)")
        let (_, job, detail) = await run(link, format: format, folder: "smoke-\(format)")
        guard let job, job.state == .done, let item = job.finished.first, job.finished.count == 1 else {
            check(name, false, detail)
            return
        }
        check("\(name): extension", item.ext == ext, "\(item.ext ?? "?") (expected \(ext))")
        if let remuxFrom {
            check("\(name): no re-encode", item.sourceAudioCodec?.hasPrefix(remuxFrom) == true && item.isReencode == false,
                  "source \(item.sourceAudioCodec ?? "?"), badge \(item.badge ?? "–")")
        }
        guard let info = try? await MediaInfo.inspect(URL(filePath: item.filepath), ffprobe: ffprobe) else {
            check("\(name): ffprobe", false, "couldn't read \(item.filepath)")
            return
        }
        check("\(name): codec", info.audioCodec == codec, "\(info.audioCodec ?? "?") (expected \(codec))")
        let cover = info.cover
        check("\(name): square cover", cover != nil && cover?.width == cover?.height,
              cover.map { "\($0.codec) \($0.width ?? 0)×\($0.height ?? 0)" } ?? "no attached picture")
        let missing = ["title", "artist", "comment"].filter { (info.tags[$0] ?? "").isEmpty }
        check("\(name): tags", missing.isEmpty, missing.isEmpty
              ? "title “\(info.tags["title"] ?? "")”, artist “\(info.tags["artist"] ?? "")”"
              : "missing \(missing.joined(separator: ", "))")
        check("\(name): comment is the source", info.tags["comment"] == link, info.tags["comment"].map { String($0.prefix(60)) } ?? "none")
        if WhereFroms.get(from: item.filepath)?.isEmpty == false {
            check("\(name): Where from", true, WhereFroms.get(from: item.filepath)?.first ?? "")
        } else {
            check("\(name): Where from", false, "no kMDItemWhereFroms")
        }
    }

    func channelArchive(_ link: String) async {
        let name = "4 Channel archive"
        print("== \(name): \(link)")
        var options = DownloadOptions()
        options.filters.maxDownloads = 3
        let (plan, job, detail) = await run(link, format: "m4a", folder: "unused", options: options)
        guard let plan, let job, job.state == .done else {
            check(name, false, detail)
            return
        }
        let total = plan.probe.itemCount
        let digits = FilenameTemplates.digits(forCount: total)
        let expected = (0..<3).map { String(format: "%0\(digits)d", total - $0) }
        let names = job.finished.map { URL(filePath: $0.filepath).lastPathComponent }
        check("\(name): three files", job.finished.count == 3, "\(job.finished.count) downloaded of \(total)")
        check("\(name): global oldest-first numbers", expected.allSatisfy { number in names.contains { $0.hasPrefix(number + " - ") } },
              "\(names.map { String($0.prefix(digits)) }.joined(separator: ", ")) (expected \(expected.joined(separator: ", ")))")
        var tracks: [String] = []
        for item in job.finished {
            if let info = try? await MediaInfo.inspect(URL(filePath: item.filepath), ffprobe: ffprobe) {
                tracks.append(info.tags["track"] ?? "?")
            }
        }
        check("\(name): track numbers", expected.allSatisfy { number in tracks.contains { $0.hasPrefix(String(Int(number)!)) } },
              tracks.joined(separator: ", "))
        let archive = plan.request.archiveFile
        let lines = (try? String(contentsOfFile: archive, encoding: .utf8))?.split(whereSeparator: \.isNewline).count ?? 0
        check("\(name): archive has 3 lines", lines == 3, "\(lines) lines in \(URL(filePath: archive).lastPathComponent)")
        // Re-run as the subscription check (SPEC §8): newest-first, stops at the first archived item.
        do {
            let fresh = try await SubscriptionCheck.newItems(at: plan.request.url, archive: archive, tools: downloader.tools)
            check("\(name): re-run finds 0 new", fresh.isEmpty, "\(fresh.count) new")
        } catch {
            check("\(name): re-run finds 0 new", false, "\(error)")
        }
    }

    func playableVideo(_ link: String) async {
        let name = "5 Plays on this Mac (MP4)"
        print("== \(name)")
        let (_, job, detail) = await run(link, format: "mp4", folder: "smoke-mp4")
        guard let job, job.state == .done, let item = job.finished.first else {
            check(name, false, detail)
            return
        }
        let playable = await Playability.isPlayable(URL(filePath: item.filepath))
        let info = try? await MediaInfo.inspect(URL(filePath: item.filepath), ffprobe: ffprobe)
        check(name, item.ext == "mp4" && playable,
              "\(item.ext ?? "?"), \(info?.videoCodec ?? "?") + \(info?.audioCodec ?? "?"), AVURLAsset.isPlayable = \(playable)"
              + (Capabilities.hardwareAV1 ? " (AV1 hardware decoding: yes)" : " (AV1 hardware decoding: no)"))
    }

    func friendlyError(_ link: String) async {
        let name = "6 Friendly error"
        print("== \(name): \(link)")
        do {
            _ = try await downloader.plan(link, formatName: "m4a")
            check(name, false, "expected an error")
        } catch let ProbeError.failed(diagnosis?) {
            check(name, diagnosis.kind != .other, "\(diagnosis.title): \(diagnosis.message)")
        } catch {
            check(name, false, "\(error)")
        }
    }
}
