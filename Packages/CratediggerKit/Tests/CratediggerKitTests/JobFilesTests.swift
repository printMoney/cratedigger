import Foundation
import Testing
@testable import CratediggerKit

/// Partial files and log files (Settings ▸ Advanced: temporary files, keep partial files, open logs).
@Suite("Job files")
struct JobFilesTests {
    private func engine(_ fake: FakeYtDlp, paths: AppPaths, keepPartialFiles: Bool = false) -> DownloadEngine {
        DownloadEngine(settings: EngineSettings(tools: fake.tools, paths: paths, coverHookExecutable: "/usr/bin/true",
                                                keepPartialFiles: keepPartialFiles, hardwareAV1: false))
    }

    @Test func partialFilesLiveInTheirOwnMovableFolder() throws {
        var paths = AppPaths.rooted(at: URL(filePath: "/tmp/home", directoryHint: .isDirectory))
        let id = try #require(UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000000"))
        #expect(paths.partialFiles.path == "/tmp/home/Caches/partial")
        #expect(paths.partialFolder(forJob: id).path == "/tmp/home/Caches/partial/1A2B3C4D-0000-0000-0000-000000000000")
        paths.partialFiles = URL(filePath: "/Volumes/Fast/Temp", directoryHint: .isDirectory)
        #expect(paths.partialFolder(forJob: id).path == "/Volumes/Fast/Temp/1A2B3C4D-0000-0000-0000-000000000000")
        #expect(AppPaths.standard(environment: [:]).partialFiles.path.hasSuffix("/Library/Caches/\(AppInfo.bundleIdentifier)/partial"))
    }

    @Test func cancelKeepsPartialFilesWhenAskedAndRetryReusesThem() async throws {
        let fake = try FakeYtDlp("""
        trap 'echo "ERROR: Interrupted by user" >&2; exit 1' INT
        echo 'YTDLP_ITEM {"id": "x", "title": "X"}'
        sleep 30 & wait $!
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths: paths, keepPartialFiles: true)
        let id = await engine.enqueue(singleRequest(paths), title: "X")
        _ = try await waitUntil(engine, id) { $0.currentIndex == 1 }
        let part = paths.partialFolder(forJob: id).appending(path: "x.m4a.part")
        try Data("half".utf8).write(to: part)
        await engine.cancel(id)
        let job = try #require(await engine.waitForCompletion(of: id))
        #expect(job.state == .cancelled)
        #expect(FileManager.default.fileExists(atPath: part.path))
        // The next run gets the same temp folder, so yt-dlp continues the .part file.
        await engine.retry(id)
        let again = try await waitUntil(engine, id) { $0.state.isRunning && !$0.arguments.isEmpty }
        #expect(again.arguments.contains("temp:\(paths.partialFolder(forJob: id).path)"))
        // Removing the job always cleans up.
        await engine.remove(id)
        _ = try await waitUntilRemoved(engine, id)
        #expect(!FileManager.default.fileExists(atPath: paths.partialFolder(forJob: id).path))
    }

    @Test func cancellingAWaitingJobKeepsPartialFilesWhenAsked() async throws {
        let fake = try FakeYtDlp("""
        trap 'exit 1' INT
        sleep 30 & wait $!
        """)
        let paths = try freshPaths()
        let engine = DownloadEngine(settings: EngineSettings(tools: fake.tools, paths: paths, coverHookExecutable: "/usr/bin/true",
                                                             parallelJobs: 1, keepPartialFiles: true, hardwareAV1: false))
        let busy = await engine.enqueue(singleRequest(paths), title: "Busy")
        let waiting = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/watch?v=bbbbbbbbbbb"), title: "Waiting")
        _ = try await waitUntil(engine, busy) { $0.state.isRunning }
        #expect(await engine.job(waiting)?.state == .queued)
        let folder = paths.partialFolder(forJob: waiting)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        await engine.cancel(waiting)
        #expect(await engine.job(waiting)?.state == .cancelled)
        #expect(FileManager.default.fileExists(atPath: folder.path))
        await engine.cancel(busy)
        _ = await engine.waitForCompletion(of: busy)
    }

    @Test func logsAreSavedAfterEachRunReadAfterARelaunchAndDeletedWithTheJob() async throws {
        let fake = try FakeYtDlp("""
        echo 'YTDLP_ITEM {"id": "abc", "title": "Song"}'
        echo "run-$$" >&2
        \(FakeYtDlp.done("abc", "song.m4a"))
        exit 0
        """)
        let paths = try freshPaths()
        let first = engine(fake, paths: paths)
        let id = await first.enqueue(singleRequest(paths), title: "AC/DC: Live")
        let done = try #require(await first.waitForCompletion(of: id))
        #expect(done.state == .done)
        let file = paths.logs.appending(path: done.logFileName)
        let saved = try String(contentsOf: file, encoding: .utf8)
        #expect(saved.hasPrefix("$ /"))
        #expect(saved.contains("YTDLP_DONE"))

        // A new launch: the restored job shows the saved log, and a new run adds to it.
        let second = engine(fake, paths: paths)
        await second.restore([done])
        let restored = try #require(await second.log(for: id))
        #expect(restored.lines.first?.hasPrefix("$ /") == true)
        await second.retry(id)
        _ = try await waitUntil(second, id) { $0.state == .done && $0.finishedAt != done.finishedAt }
        let both = try #require(await second.log(for: id))
        #expect(both.lines.filter { $0.hasPrefix("$ /") }.count == 2)
        #expect(try String(contentsOf: file, encoding: .utf8).components(separatedBy: "\n$ /").count == 2)

        // Off the list: the log goes, the finished song stays in the Library.
        await second.remove(id)
        let hidden = try await waitUntil(second, id) { $0.hiddenFromQueue == true }
        #expect(hidden.finished.count == 1)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test(arguments: [
        ("AC/DC: Live", "AC-DC- Live"),
        ("  .hidden  ", "hidden"),
        ("", "Download"),
        ("line\nbreak", "line-break"),
    ])
    func logFileNamesAreSafeAndReadable(title: String, expected: String) throws {
        let request = JobRequest(url: try #require(URL(string: "https://www.youtube.com/watch?v=abcdefghijk")), kind: .single,
                                 site: .youtube, format: .m4a, destinationFolder: "/tmp")
        let id = try #require(UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000000"))
        let job = DownloadJob(id: id, request: request, title: title)
        #expect(job.logFileName == "\(expected) (1A2B3C4D).log")
        let long = DownloadJob(id: id, request: request, title: String(repeating: "a", count: 300))
        #expect(long.logFileName.count == 80 + " (1A2B3C4D).log".count)
    }
}

/// Polls until the engine no longer lists the job.
func waitUntilRemoved(_ engine: DownloadEngine, _ id: UUID) async throws -> Bool {
    for _ in 0..<200 {
        if await engine.job(id) == nil { return true }
        try await Task.sleep(for: .milliseconds(50))
    }
    Issue.record("job \(id) was not removed")
    return false
}
