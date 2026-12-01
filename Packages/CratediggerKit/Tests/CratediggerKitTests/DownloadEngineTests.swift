import Foundation
import Testing
@testable import CratediggerKit

/// A stand-in yt-dlp: a shell script that plays back a scenario with real protocol lines.
struct FakeYtDlp {
    let folder: URL

    init(_ body: String) throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/fake-ytdlp-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let script = folder.appending(path: "yt-dlp_macos")
        try ("#!/bin/sh\ndir=$(cd \"$(dirname \"$0\")\" && pwd)\n" + body).write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)
    }

    var tools: ToolPaths {
        ToolPaths(ytDlp: folder.appending(path: "yt-dlp_macos").path, ffmpeg: "/usr/bin/true", ffprobe: "/usr/bin/true", deno: "/usr/bin/true")
    }

    /// Lines that finish one item called `name` with a real file next to the script.
    static func done(_ id: String, _ name: String, codec: String = "mp4a.40.2") -> String {
        """
        touch "$dir/\(name)"
        echo "YTDLP_DONE {\\"id\\": \\"\(id)\\", \\"title\\": \\"\(id)\\", \\"filepath\\": \\"$dir/\(name)\\", \\"ext\\": \\"m4a\\", \\"acodec\\": \\"\(codec)\\", \\"vcodec\\": \\"none\\", \\"abr\\": 129.4}"

        """
    }

    func engine(parallel: Int = 3) throws -> (DownloadEngine, AppPaths) {
        let paths = try freshPaths()
        let settings = EngineSettings(tools: tools, paths: paths, coverHookExecutable: "/usr/bin/true", parallelJobs: parallel, hardwareAV1: false)
        return (DownloadEngine(settings: settings), paths)
    }
}

func singleRequest(_ paths: AppPaths, url: String = "https://www.youtube.com/watch?v=abcdefghijk", kind: LinkKind = .single,
                   items: Int? = nil) -> JobRequest {
    JobRequest(url: URL(string: url)!, kind: kind, site: .youtube, format: .m4a,
               destinationFolder: paths.musicFolder.path, itemCount: items)
}

/// Polls until the job matches (the engine runs on its own).
func waitUntil(_ engine: DownloadEngine, _ id: UUID, _ condition: @escaping @Sendable (DownloadJob) -> Bool) async throws -> DownloadJob {
    for _ in 0..<200 {
        if let job = await engine.job(id), condition(job) { return job }
        try await Task.sleep(for: .milliseconds(50))
    }
    return try #require(await engine.job(id), "job vanished")
}

@Suite("DownloadEngine")
struct DownloadEngineTests {
    @Test func runsAJobToDoneWithBadgeAndWhereFrom() async throws {
        let fake = try FakeYtDlp("""
        echo 'YTDLP_ITEM {"id": "abc", "title": "Song", "webpage_url": "https://www.youtube.com/watch?v=abcdefghijk"}'
        echo 'YTDLP_PROGRESS {"status": "downloading", "downloaded_bytes": 50, "total_bytes": 100, "speed": 1000}'
        echo 'YTDLP_PROGRESS {"status": "finished", "downloaded_bytes": 100, "total_bytes": 100}'
        echo 'YTDLP_PP {"status": "started", "postprocessor": "EmbedThumbnail"}' >&2
        \(FakeYtDlp.done("abc", "song.m4a"))
        exit 0
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        let job = try #require(await engine.waitForCompletion(of: id))
        #expect(job.state == .done)
        #expect(job.finished.count == 1)
        let item = try #require(job.finished.first)
        #expect(item.badge == "No re-encode · AAC 129 kbps")
        #expect(WhereFroms.get(from: item.filepath) == ["https://www.youtube.com/watch?v=abcdefghijk"])
        #expect(job.arguments.suffix(2) == ["--", "https://www.youtube.com/watch?v=abcdefghijk"])
        #expect(job.arguments.contains("--no-playlist"))
        #expect(!FileManager.default.fileExists(atPath: paths.partialFolder(forJob: id).path))
        let log = try #require(await engine.log(for: id))
        #expect(log.lines.first?.hasPrefix("$ /") == true)
    }

    @Test func skippedAndFailedItemsAreCountedSeparately() async throws {
        let fake = try FakeYtDlp("""
        echo 'YTDLP_ITEM {"id": "a", "title": "A", "playlist_index": 1, "n_entries": 3}'
        echo "ERROR: [youtube] aaaaaaaaaaa: Private video. Sign in if you've been granted access to this video" >&2
        echo 'YTDLP_ITEM {"id": "b", "title": "B", "playlist_index": 2, "n_entries": 3}'
        \(FakeYtDlp.done("b", "b.m4a"))
        echo 'YTDLP_ITEM {"id": "c", "title": "C", "playlist_index": 3, "n_entries": 3}'
        echo 'ERROR: [youtube] ccccccccccc: Unable to download webpage: HTTP Error 404: Not Found' >&2
        echo 'YTDLP_LIST {"id": "PLx"}'
        exit 1
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/playlist?list=PLx", kind: .playlist, items: 3), title: "List")
        let job = try #require(await engine.waitForCompletion(of: id))
        #expect(job.state == .done) // something arrived: not "failed"
        #expect(job.finished.map(\.id) == ["b"])
        #expect(job.skipped == 1)
        #expect(job.failures.map(\.diagnosis.kind) == [.notFound])
        #expect(job.diagnosis?.kind == .notFound)
        #expect(job.currentIndex == 3 && job.totalCount == 3)
    }

    @Test func pauseKeepsTheJobAndResumeRunsItAgain() async throws {
        let fake = try FakeYtDlp("""
        if [ -f "$dir/started" ]; then
        \(FakeYtDlp.done("x", "x.m4a"))
          exit 0
        fi
        touch "$dir/started"
        trap 'echo "ERROR: Interrupted by user" >&2; exit 1' INT
        echo 'YTDLP_ITEM {"id": "x", "title": "X"}'
        sleep 30 & wait $!
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths), title: "X")
        _ = try await waitUntil(engine, id) { $0.currentIndex == 1 }
        await engine.pause(id)
        let paused = try #require(await engine.waitForCompletion(of: id))
        #expect(paused.state == .paused)
        #expect(paused.failures.isEmpty, "the interruption is not a failure")
        await engine.resume(id)
        let finished = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(finished.state == .done && finished.finished.count == 1)
    }

    @Test func cancelStopsAndDeletesPartialFiles() async throws {
        let fake = try FakeYtDlp("""
        trap 'echo "ERROR: Interrupted by user" >&2; exit 1' INT
        echo 'YTDLP_ITEM {"id": "x", "title": "X"}'
        sleep 30 & wait $!
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths), title: "X")
        _ = try await waitUntil(engine, id) { $0.currentIndex == 1 }
        let partial = paths.partialFolder(forJob: id)
        try Data("half".utf8).write(to: partial.appending(path: "x.m4a.part"))
        await engine.cancel(id)
        let job = try #require(await engine.waitForCompletion(of: id))
        #expect(job.state == .cancelled)
        #expect(!FileManager.default.fileExists(atPath: partial.path))
    }

    @Test func missingFormatIsRetriedOnceWithARelaxedSelector() async throws {
        let fake = try FakeYtDlp("""
        if [ ! -f "$dir/tried" ]; then
          touch "$dir/tried"
          echo 'ERROR: [youtube] abcdefghijk: Requested format is not available. Use --list-formats for a list of available formats' >&2
          exit 1
        fi
        \(FakeYtDlp.done("abc", "song.m4a"))
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        let job = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(job.state == .done)
        #expect(job.retries == 1)
        #expect(job.arguments.contains("ba[acodec^=mp4a]/ba[acodec^=mp3]/ba/b/ba*/b*"))
    }

    @Test func rateLimitWaitsThirtyMinutesThenGoesGentle() async throws {
        let fake = try FakeYtDlp("""
        echo 'ERROR: [youtube] abcdefghijk: Unable to download API page: HTTP Error 429: Too Many Requests' >&2
        exit 1
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        let job = try await waitUntil(engine, id) { $0.retries == 1 }
        #expect(job.state == .queued)
        #expect(job.request.options.pace == .gentle)
        let wait = try #require(job.resumeAt).timeIntervalSinceNow
        #expect(wait > 29 * 60 && wait <= 30 * 60)
        #expect(job.diagnosis?.kind == .rateLimited)
    }

    /// M3 review: the bare-channel fallback returns an empty list for "Topic" channels,
    /// so the job fails with the Releases hint instead of "succeeding" with nothing.
    @Test func topicChannelFailsWithAReleasesHint() async throws {
        let fake = try FakeYtDlp("""
        echo 'ERROR: [youtube:tab] @SomeArtist-Topic: This channel does not have a videos tab' >&2
        exit 1
        """)
        let (engine, paths) = try fake.engine()
        let request = singleRequest(paths, url: "https://www.youtube.com/@SomeArtist-Topic/videos", kind: .channel, items: 12)
        let id = await engine.enqueue(request, title: "Some Artist - Topic")
        let job = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(job.state == .failed)
        #expect(job.diagnosis?.kind == .missingChannelTab)
        #expect(job.diagnosis?.action == .useReleasesTab)
        #expect(job.retries == 0)
    }

    @Test func parallelLimitQueuesTheRest() async throws {
        let fake = try FakeYtDlp("""
        sleep 1
        \(FakeYtDlp.done("abc", "song-$$.m4a"))
        """)
        let (engine, paths) = try fake.engine(parallel: 1)
        let first = await engine.enqueue(singleRequest(paths), title: "One")
        let second = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/watch?v=bbbbbbbbbbb"), title: "Two")
        #expect(await engine.job(first)?.state == .downloading)
        #expect(await engine.job(second)?.state == .queued)
        #expect(try await waitUntil(engine, second) { $0.state.isFinished }.state == .done)
        #expect(await engine.job(first)?.state == .done)
    }

    @Test func missingYtDlpFailsWithAToolsMessage() async throws {
        let paths = try freshPaths()
        let tools = ToolPaths(ytDlp: "/nonexistent/yt-dlp_macos", ffmpeg: "/usr/bin/true", ffprobe: "/usr/bin/true", deno: "/usr/bin/true")
        let engine = DownloadEngine(settings: EngineSettings(tools: tools, paths: paths, coverHookExecutable: "/usr/bin/true"))
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        let job = try #require(await engine.waitForCompletion(of: id))
        #expect(job.state == .failed)
        #expect(job.diagnosis?.kind == .toolMissing)
    }

    @Test func forgettingFilesKeepsThemOnDiskAndTheRestOfTheJob() async throws {
        let fake = try FakeYtDlp("""
        echo 'YTDLP_ITEM {"id": "a", "title": "A", "playlist_index": 1, "n_entries": 2}'
        \(FakeYtDlp.done("a", "a.m4a"))
        echo 'YTDLP_ITEM {"id": "b", "title": "B", "playlist_index": 2, "n_entries": 2}'
        \(FakeYtDlp.done("b", "b.m4a"))
        exit 0
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/playlist?list=PLx", kind: .playlist, items: 2), title: "List")
        let done = try #require(await engine.waitForCompletion(of: id))
        #expect(done.finished.map(\.id) == ["a", "b"])
        let forgotten = try #require(done.finished.first(where: { $0.id == "a" }))
        await engine.forget(files: [forgotten.filepath], in: id)
        await engine.forget(files: [forgotten.filepath], in: UUID()) // unknown job: nothing happens
        let job = try #require(await engine.job(id))
        #expect(job.state == .done)
        #expect(job.finished.map(\.id) == ["b"])
        #expect(FileManager.default.fileExists(atPath: forgotten.filepath)) // only the list entry goes
    }

    @Test func settingsAndArchiveHelpers() throws {
        let paths = try freshPaths()
        #expect(EngineSettings(tools: .homebrew, paths: paths, coverHookExecutable: "/x", parallelJobs: 0).parallelJobs == 1)
        #expect(EngineSettings(tools: .homebrew, paths: paths, coverHookExecutable: "/x", parallelJobs: 9).parallelJobs == 6)
        let archive = paths.musicFolder.appending(path: "archive.txt")
        try FileManager.default.createDirectory(at: paths.musicFolder, withIntermediateDirectories: true)
        try "youtube aaa\nyoutube bbb\n".write(to: archive, atomically: true, encoding: .utf8)
        #expect(ArchiveFile.count(of: ["aaa", "ccc", "bbb"], in: archive.path) == 2)
        #expect(ArchiveFile.ids(in: "/nonexistent") == [])
        let file = paths.musicFolder.appending(path: "song.m4a")
        try Data().write(to: file)
        #expect(WhereFroms.set(["https://example.com/a"], on: file.path))
        #expect(WhereFroms.get(from: file.path) == ["https://example.com/a"])
    }
}

@Suite("JobRunner")
struct JobRunnerTests {
    @Test func linesKeepTheirOrderAcrossStdoutAndStderr() async throws {
        let fake = try FakeYtDlp("""
        for i in 1 2 3 4 5 6; do echo "out $i"; echo "err $i" >&2; done
        exit 3
        """)
        let lines = LineCollector()
        let exit = try await JobRunner.run(executable: URL(filePath: fake.tools.ytDlp), arguments: [], environment: [:]) { lines.append($0) }
        #expect(exit == ProcessExit(status: 3, signaled: false))
        #expect(lines.lines == (1...6).flatMap { ["out \($0)", "err \($0)"] })
    }

    @Test func environmentPutsTheToolsFirst() {
        let tools = ToolPaths(ytDlp: "/T/yt-dlp/yt-dlp_macos", ffmpeg: "/T/ffmpeg", ffprobe: "/T/ffprobe", deno: "/T/deno")
        let environment = JobRunner.environment(for: tools, base: ["PATH": "/usr/bin:/bin", "HOME": "/Users/me"])
        #expect(environment["PATH"] == "/T:/T/yt-dlp:/usr/bin:/bin")
        #expect(environment["HOME"] == "/Users/me" && environment["XDG_CACHE_HOME"] == nil)
        #expect(JobRunner.environment(for: tools, base: ["CRATEDIGGER_HOME": "/t"])["XDG_CACHE_HOME"] == "/t/Caches")
        #expect(ProcessExit(status: 101, signaled: false).succeeded, "--max-downloads reached is a success")
    }
}

final class LineCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [String] = []
    func append(_ line: String) { lock.withLock { stored.append(line) } }
    var lines: [String] { lock.withLock { stored } }
}

@Suite("DownloadJob progress")
struct DownloadJobProgressTests {
    @Test func countsWhatWillActuallyDownload() throws {
        var request = JobRequest(url: URL(string: "https://www.youtube.com/@x/videos")!, kind: .channel, site: .youtube,
                                 format: .m4a, destinationFolder: "/M", itemCount: 243)
        request.options.filters.maxDownloads = 3
        var job = DownloadJob(request: request, title: "X")
        job.totalCount = 243
        #expect(job.targetCount == 3 && job.currentNumber == 1)
        job.finished = [FinishedItem(id: "a", title: "A", filepath: "/M/a.m4a", ext: "m4a", sourceAudioCodec: nil, badge: nil, isReencode: false, playable: nil)]
        job.fraction = 0.5
        #expect(job.currentNumber == 2)
        #expect(abs((job.overallFraction ?? 0) - 0.5) < 0.0001)
        // A re-run: 240 of 243 already in the archive leaves 3.
        var rerun = DownloadJob(request: JobRequest(url: request.url, kind: .channel, site: .youtube, format: .m4a, destinationFolder: "/M", itemCount: 243), title: "X")
        rerun.alreadyInArchive = 240
        #expect(rerun.targetCount == 3)
        // Hand-picked items.
        var picked = rerun
        picked.alreadyInArchive = 0
        picked.request.options.filters.selectedIDs = ["a", "b"]
        #expect(picked.targetCount == 2)
        // A single video has no "n of N".
        let single = DownloadJob(request: JobRequest(url: request.url, kind: .single, site: .youtube, format: .m4a, destinationFolder: "/M"), title: "S")
        #expect(single.targetCount == nil && single.overallFraction == nil)
    }
}
