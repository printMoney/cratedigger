import Foundation
import Testing
@testable import CratediggerKit

@Suite("M5: quitting and resuming")
struct QuitTests {
    private func engine(_ fake: FakeYtDlp, _ paths: AppPaths, parallel: Int = 3) -> DownloadEngine {
        DownloadEngine(settings: EngineSettings(tools: fake.tools, paths: paths, coverHookExecutable: "/usr/bin/true", parallelJobs: parallel, hardwareAV1: false))
    }

    @Test func quittingStopsEveryProcessAndKeepsThePartialFiles() async throws {
        let fake = try FakeYtDlp("""
        echo $$ >> "$dir/pids.txt"
        trap 'echo "ERROR: Interrupted by user" >&2; exit 1' INT
        echo 'YTDLP_ITEM {"id": "x", "title": "X"}'
        sleep 30 & wait $!
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths, parallel: 1)
        let running = await engine.enqueue(singleRequest(paths), title: "Running")
        let waiting = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/watch?v=bbbbbbbbbbb"), title: "Waiting")
        _ = try await waitUntil(engine, running) { $0.currentIndex == 1 }
        let part = paths.partialFolder(forJob: running).appending(path: "x.part")
        try Data("half".utf8).write(to: part)
        await engine.stopForQuit()
        let pids = try String(contentsOf: fake.folder.appending(path: "pids.txt"), encoding: .utf8).split(separator: "\n").compactMap { Int32($0) }
        #expect(pids.count == 1) // the waiting job never started
        #expect(pids.allSatisfy { kill($0, 0) != 0 })
        for id in [running, waiting] {
            let job = try #require(await engine.job(id))
            #expect(job.state == .paused && job.interrupted == true)
        }
        #expect(FileManager.default.fileExists(atPath: part.path))
    }

    @Test func aStubbornProcessIsStoppedAnyway() async throws {
        let fake = try FakeYtDlp("""
        trap '' INT
        echo 'YTDLP_ITEM {"id": "x", "title": "X"}'
        exec sleep 30
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let id = await engine.enqueue(singleRequest(paths), title: "X")
        _ = try await waitUntil(engine, id) { $0.currentIndex == 1 }
        let clock = ContinuousClock()
        let took = await clock.measure { await engine.stopForQuit(within: .milliseconds(400)) }
        #expect(took < .seconds(3))
        #expect(await engine.job(id)?.state == .paused)
    }

    @Test func nothingStartsOnItsOwnAfterALaunchAndTheUserDecides() async throws {
        let fake = try FakeYtDlp(FakeYtDlp.done("abc", "song.m4a") + "exit 0")
        let paths = try freshPaths()
        func saved(_ state: DownloadJob.State) -> DownloadJob {
            var job = DownloadJob(request: singleRequest(paths, url: "https://www.youtube.com/watch?v=\(UUID().uuidString.prefix(11))"), title: "\(state)")
            job.state = state
            return job
        }
        let jobs = [saved(.downloading), saved(.queued), saved(.paused)]
        let first = engine(fake, paths)
        await first.restore(jobs)
        #expect(await first.allJobs().map(\.state) == [.paused, .paused, .paused])
        #expect(await first.allJobs().map(\.interrupted) == [true, true, nil])
        await first.resumeInterrupted()
        _ = try await waitUntil(first, jobs[0].id) { $0.state == .done }
        _ = try await waitUntil(first, jobs[1].id) { $0.state == .done }
        #expect(await first.job(jobs[2].id)?.state == .paused) // paused by hand before: stays
        let second = engine(fake, paths)
        await second.restore(jobs)
        await second.dismissInterrupted()
        await second.resumeInterrupted()
        #expect(await second.allJobs().allSatisfy { $0.state == .paused && $0.interrupted == nil })
    }

    @Test func pauseAllAndResumeAll() async throws {
        let fake = try FakeYtDlp("""
        trap 'exit 1' INT
        echo 'YTDLP_ITEM {"id": "x", "title": "X"}'
        sleep 30 & wait $!
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths, parallel: 1)
        let a = await engine.enqueue(singleRequest(paths), title: "A")
        let b = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/watch?v=bbbbbbbbbbb"), title: "B")
        _ = try await waitUntil(engine, a) { $0.currentIndex == 1 }
        await engine.pauseAll()
        _ = try await waitUntil(engine, a) { $0.state == .paused }
        let second = try #require(await engine.job(b))
        #expect(second.state == .paused && second.interrupted == nil)
        await engine.resumeAll()
        _ = try await waitUntil(engine, a) { $0.state.isRunning }
        #expect(await engine.job(b)?.state == .queued)
        await engine.stopForQuit()
    }
}

@Suite("M5: Homebrew advice")
struct HomebrewAdviceTests {
    @Test(arguments: [("2026.10.26", "2026.11.23", true), ("2026.11.23", "2026.11.23", false), ("2026.12.01", "2026.11.23", false),
                      ("2026.9.30", "2026.10.01", true), ("2026.11.23", "2026.11.23.232845", true), ("nightly", "2026.11.23", false)])
    func olderVersions(installed: String, latest: String, older: Bool) {
        #expect(HomebrewAdvice.isOlder(installed, than: latest) == older)
        #expect(HomebrewAdvice.message(installed: installed, latest: latest).contains("brew upgrade") == older)
    }

    @Test func unknownVersionsMakeNoClaims() {
        #expect(!HomebrewAdvice.isOlder(nil, than: "2026.11.23") && !HomebrewAdvice.isOlder("2026.11.23", than: nil))
        #expect(HomebrewAdvice.message(installed: nil, latest: nil).hasSuffix("doesn't update them."))
    }
}

@Suite("M5: what a row says")
struct RowStateTests {
    /// The real order of a run (2026-11-30): cover steps first, then the download, then the rest.
    @Test func downloadingIsShownAgainAfterTheCoverSteps() async throws {
        let fake = try FakeYtDlp("""
        echo 'YTDLP_PP {"status": "started", "postprocessor": "MetadataParser"}' >&2
        echo 'YTDLP_ITEM {"id": "abc", "title": "Song"}'
        echo 'YTDLP_PP {"status": "started", "postprocessor": "ThumbnailsConvertor"}' >&2
        echo 'YTDLP_PP {"status": "started", "postprocessor": "Exec"}' >&2
        sleep 0.4
        echo 'YTDLP_PROGRESS {"status": "downloading", "downloaded_bytes": 40, "total_bytes": 100, "speed": 1000, "eta": 2}'
        while [ ! -f "$dir/go" ]; do sleep 0.05; done
        echo 'YTDLP_PROGRESS {"status": "finished", "downloaded_bytes": 100, "total_bytes": 100}'
        echo 'YTDLP_PP {"status": "started", "postprocessor": "ExtractAudio"}' >&2
        while [ ! -f "$dir/end" ]; do sleep 0.05; done
        \(FakeYtDlp.done("abc", "song.m4a"))
        exit 0
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        _ = try await waitUntil(engine, id) { $0.state == .processing && $0.activity == "Processing cover" }
        let downloading = try await waitUntil(engine, id) { $0.fraction == 0.4 }
        #expect(downloading.state == .downloading && downloading.activity == nil && downloading.speed == 1000)
        FileManager.default.createFile(atPath: fake.folder.appending(path: "go").path, contents: nil)
        let extracting = try await waitUntil(engine, id) { $0.activity == "Extracting audio" }
        #expect(extracting.state == .processing)
        FileManager.default.createFile(atPath: fake.folder.appending(path: "end").path, contents: nil)
        #expect(try #require(await engine.waitForCompletion(of: id)).state == .done)
    }
}

@Suite("M5: summary, notices, hotkey")
struct SummaryTests {
    private func job(_ state: DownloadJob.State, _ change: (inout DownloadJob) -> Void = { _ in }) throws -> DownloadJob {
        var job = DownloadJob(request: JobRequest(url: try #require(URL(string: "https://www.youtube.com/watch?v=abcdefghijk")), kind: .single, site: .youtube,
                                                  format: .m4a, destinationFolder: "/m"), title: "Song")
        job.state = state
        change(&job)
        return job
    }

    @Test func theQueueInNumbers() throws {
        let summary = QueueSummary([
            try job(.downloading) { $0.fraction = 0.5 }, try job(.processing) { $0.fraction = 1 }, try job(.queued), try job(.paused), try job(.done),
            try job(.downloading) { $0.hiddenFromQueue = true },
        ])
        #expect(summary.running == 2 && summary.queued == 1 && summary.paused == 1 && summary.active == 3)
        #expect(abs((summary.fraction ?? 0) - 0.5) < 0.001)
        #expect(summary.text == "2 downloading · 1 queued · 1 paused")
        let idle = QueueSummary([try job(.done)])
        #expect(idle.fraction == nil && idle.text == nil && idle.active == 0)
    }

    @Test func onlyTheStepIntoDoneOrFailedIsNews() throws {
        let item = FinishedItem(id: "a", title: "A", filepath: "/m/a.m4a", badge: "No re-encode · AAC 129 kbps", isReencode: false)
        let running = try job(.downloading)
        let done = try job(.done) { $0.finished = [item] }
        let notice = try #require(DownloadNotice.between(running, done))
        #expect(notice.kind == .finished && notice.title == "Song" && notice.body == "Downloaded · No re-encode · AAC 129 kbps")
        let failed = try #require(DownloadNotice.between(running, try job(.failed) { $0.diagnosis = ErrorInterpreter.diagnose(line: "ERROR: HTTP Error 404: Not Found") }))
        #expect(failed.kind == .failed && failed.title.contains("Song") && !failed.body.isEmpty)
        // Restored, repeated, cancelled, paused: no news.
        #expect(DownloadNotice.between(nil, done) == nil)
        #expect(DownloadNotice.between(done, done) == nil)
        #expect(DownloadNotice.between(running, try job(.cancelled)) == nil)
        #expect(DownloadNotice.between(running, try job(.paused)) == nil)
        let list = try job(.done) {
            $0.request.kind = .playlist
            $0.finished = [item, FinishedItem(id: "b", title: "B", filepath: "/m/b.m4a", isReencode: false)]
            $0.failures = [ItemFailure(itemID: "c", diagnosis: Diagnosis(kind: .notFound, line: "x"))]
        }
        #expect(DownloadNotice.between(running, list)?.body == "2 files downloaded · 1 failed")
        #expect(DownloadNotice.between(running, try job(.done) { $0.alreadyInArchive = 9 })?.body == "Up to date: nothing new.")
    }

    @Test func hotkeysReadAndCheckLikeApples() throws {
        #expect(HotKey.standard.display == "⌥⌘D" && HotKey.standard.problem == nil)
        let all = HotKey(keyCode: 0, modifiers: [.command, .shift, .control, .option], keyLabel: "A")
        #expect(all.display == "⌃⌥⇧⌘A" && all.problem == nil)
        #expect(HotKey(keyCode: 0, modifiers: [], keyLabel: "A").problem != nil)
        #expect(HotKey(keyCode: 0, modifiers: .shift, keyLabel: "A").problem != nil)
        #expect(HotKey(keyCode: 8, modifiers: .command, keyLabel: "C").problem != nil)
        #expect(HotKey(keyCode: 96, modifiers: [], keyLabel: "F5").problem == nil)
        #expect(try JSONDecoder().decode(HotKey.self, from: JSONEncoder().encode(all)) == all)
        // ⌥⌘D belongs to macOS (hide the Dock) on a standard Mac.
        #expect(HotKey.preferred { _ in false }.display == "⌥⌘D")
        #expect(HotKey.preferred { $0 == .standard }.display == "⌃⌥⌘D")
    }
}

extension SmartFieldTests {
    @Test func clipboardLinksFollowTheSameRulesAsTheField() async throws {
        host.instant = { url in
            if url.absoluteString.contains("missing") { throw ProbeError.failed(Diagnosis(kind: .notFound, line: "ERROR: HTTP Error 404: Not Found")) }
            var item = ProbeItem(id: "x", title: "Song")
            item.categories = url.absoluteString.contains("music") ? ["Music"] : []
            return .item(item)
        }
        field.text = "untouched" // what is being typed in the window is none of its business
        let mixed = await field.planQuickly("see https://soundcloud.com/a/b and https://vimeo.com/1 and https://vimeo.com/music1 https://vimeo.com/missing https://vimeo.com/1", format: nil)
        #expect(mixed.planned.map(\.request.format) == [.m4a, .mp4, .m4a])
        #expect(mixed.unreadable.map(\.url.lastPathComponent) == ["missing"])
        let forced = await field.planQuickly("https://vimeo.com/1", format: .mp3)
        #expect(forced.planned.map(\.request.format) == [.mp3] && forced.planned.first?.request.destinationFolder.hasPrefix("/home/Music") == true)
        #expect(await field.planQuickly("just words", format: nil).planned.isEmpty)
        #expect(field.text == "untouched" && host.added.isEmpty)
    }
}
