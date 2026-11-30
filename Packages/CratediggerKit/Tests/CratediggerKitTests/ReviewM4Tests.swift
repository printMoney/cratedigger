import Foundation
import Testing
@testable import CratediggerKit

/// Regression tests for the M4 review (numbers = findings in docs/PLAN.md).
@Suite("M4 review: files and lists")
struct ReviewM4FileTests {
    /// Reads `-o` and the destination like yt-dlp would: $name is the file to write.
    static let parseOutput = """
    out=""; dest=""
    while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift;; -P) case "$2" in temp:*) ;; *) dest="$2";; esac; shift;; esac; shift; done
    name="$dest/${out%'.%(ext)s'}.m4a"

    """

    private func settings(_ fake: FakeYtDlp, _ paths: AppPaths, parallel: Int = 3, network: NetworkOptions = NetworkOptions()) -> EngineSettings {
        EngineSettings(tools: fake.tools, paths: paths, coverHookExecutable: "/usr/bin/true", parallelJobs: parallel, network: network, hardwareAV1: false)
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/m4-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func job(_ url: String = "https://www.youtube.com/watch?v=abcdefghijk", kind: LinkKind = .single, format: OutputFormat = .m4a,
                     finished: [FinishedItem] = [], state: DownloadJob.State = .done) throws -> DownloadJob {
        let request = JobRequest(url: try #require(URL(string: url)), kind: kind, site: .youtube, format: format, destinationFolder: "/m")
        var job = DownloadJob(request: request, title: "Job")
        job.finished = finished
        job.state = state
        return job
    }

    private func item(_ path: String, id: String = "abcdefghijk", page: String? = nil) -> FinishedItem {
        FinishedItem(id: id, title: "Song \(id)", filepath: path, ext: "m4a", isReencode: false, page: page)
    }

    // MARK: 1 Download Again

    @Test func aReplacementOnlyTakesOverWhenComplete() async throws {
        let folder = try temporaryFolder()
        let old = folder.appending(path: "243 - Song.m4a")
        try Data("old".utf8).write(to: old)
        let failing = try FakeYtDlp("""
        echo 'YTDLP_ITEM {"id": "abcdefghijk", "title": "Song"}'
        echo 'ERROR: unable to download video data: HTTP Error 403: Forbidden' >&2
        exit 1
        """)
        let paths = try freshPaths()
        var request = JobRequest(url: try #require(URL(string: "https://www.youtube.com/watch?v=abcdefghijk")), kind: .single, site: .youtube,
                                 format: .m4a, destinationFolder: folder.path)
        request.replaces = old.path
        let first = DownloadEngine(settings: settings(failing, paths))
        let failed = try #require(await first.waitForCompletion(of: await first.enqueue(request, title: "Song")))
        #expect(failed.state == .failed)
        #expect(try String(contentsOf: old, encoding: .utf8) == "old") // untouched

        let working = try FakeYtDlp(Self.parseOutput + """
        echo 'YTDLP_ITEM {"id": "abcdefghijk", "title": "Song", "webpage_url": "https://www.youtube.com/watch?v=abcdefghijk"}'
        echo 'YTDLP_PROGRESS {"status": "finished", "downloaded_bytes": 3, "total_bytes": 3}'
        printf new > "$name"; printf cover > "${name%.m4a}.jpg"
        echo "YTDLP_DONE {\\"id\\": \\"abcdefghijk\\", \\"title\\": \\"Song\\", \\"filepath\\": \\"$name\\", \\"ext\\": \\"m4a\\", \\"acodec\\": \\"mp4a.40.2\\"}"
        exit 0
        """)
        let second = DownloadEngine(settings: settings(working, paths))
        let done = try #require(await second.waitForCompletion(of: await second.enqueue(request, title: "Song")))
        #expect(done.state == .done)
        #expect(done.finished.map(\.filepath) == [old.path])
        #expect(try String(contentsOf: old, encoding: .utf8) == "new")
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted() == ["243 - Song.jpg", "243 - Song.m4a"])
        #expect(WhereFroms.get(from: old.path) == ["https://www.youtube.com/watch?v=abcdefghijk"])
    }

    @Test func aFileThatBelongsToAnotherDownloadIsNotReportedAsDownloaded() async throws {
        let fake = try FakeYtDlp("""
        echo 'YTDLP_ITEM {"id": "second00000", "title": "Song"}'
        touch "$dir/song.m4a"
        echo "YTDLP_DONE {\\"id\\": \\"second00000\\", \\"title\\": \\"Song\\", \\"filepath\\": \\"$dir/song.m4a\\", \\"ext\\": \\"m4a\\", \\"acodec\\": \\"mp4a.40.2\\"}"
        exit 0
        """)
        let paths = try freshPaths()
        let engine = DownloadEngine(settings: settings(fake, paths))
        await engine.restore([try job(finished: [item(fake.folder.appending(path: "song.m4a").path, id: "first000000")])])
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        let result = try #require(await engine.waitForCompletion(of: id))
        #expect(result.finished.isEmpty)
        #expect(result.failures.first?.diagnosis.message.contains("already belongs to") == true)
    }

    @Test func downloadAgainKeepsTheNameAndNeverTouchesAnotherPreset() throws {
        let page = "https://www.youtube.com/watch?v=abcdefghijk"
        let aac = item("/m/243 - A - B.m4a", page: page)
        let owner = try job("https://www.youtube.com/@x/videos", kind: .channel, finished: [aac])
        let disk = NameCheck.Files(exists: { ["/m/243 - A - B.m4a"].contains($0) }, whereFrom: { _ in [] })
        let options = DownloadOptions()
        let same = try #require(Redownload.request(for: aac, in: owner, as: .m4a, options: options, jobs: [owner], files: disk))
        #expect(same.replaces == "/m/243 - A - B.m4a" && same.fileName == nil && same.kind == .single && same.url.absoluteString == page)
        let alac = try #require(Redownload.request(for: aac, in: owner, as: .lossless, options: options, jobs: [owner], files: disk))
        #expect(alac.fileName == "243 - A - B (ALAC)" && alac.replaces == nil)
        let mp3 = try #require(Redownload.request(for: aac, in: owner, as: .mp3, options: options, jobs: [owner], files: disk))
        #expect(mp3.fileName == "243 - A - B" && mp3.replaces == nil && mp3.destinationFolder == "/m")
        // Moved or deleted: the same name is free again.
        let gone = NameCheck.Files(exists: { _ in false }, whereFrom: { _ in [] })
        #expect(Redownload.request(for: aac, in: owner, as: .m4a, options: options, jobs: [owner], files: gone)?.fileName == "243 - A - B")
        // Its name is used literally.
        let odd = item("/m/100% - %(title)s.m4a", page: page)
        let request = try #require(Redownload.request(for: odd, in: owner, as: .mp3, options: options, jobs: [owner], files: gone))
        let context = BuildContext(tools: ToolPaths(ytDlp: "y", ffmpeg: "f", ffprobe: "p", deno: "d"), coverHookExecutable: "c", tempFolder: "/t")
        let arguments = try ArgumentBuilder.arguments(for: request, context: context)
        let output = try #require(arguments.firstIndex(of: "-o"))
        #expect(arguments[output + 1] == "100%% - %%(title)s.%(ext)s")
        #expect(arguments.contains("--no-playlist"))
    }

    // MARK: 3 its own page, never a list

    @Test func downloadAgainNeverFallsBackToTheWholeChannel() throws {
        let channel = try job("https://www.youtube.com/@x/videos", kind: .channel)
        func files(_ from: [String]) -> NameCheck.Files { NameCheck.Files(exists: { _ in false }, whereFrom: { _ in from }) }
        let noID = item("/m/a.m4a", id: "not-a-video-id")
        #expect(noID.redownloadURL(in: channel, files: files([])) == nil)
        #expect(noID.redownloadURL(in: channel, files: files(["https://www.youtube.com/@x/videos"])) == nil)
        #expect(noID.redownloadURL(in: channel, files: files(["Someone’s iPhone", "file:///etc/passwd", "ytsearch5:x", "https://vimeo.com/123"]))?
            .absoluteString == "https://vimeo.com/123")
        #expect(item("/m/a.m4a").redownloadURL(in: channel, files: files([]))?.absoluteString == "https://www.youtube.com/watch?v=abcdefghijk")
    }

    // MARK: 1 name clashes

    @Test func nameClashesAreResolvedBeforeDownloading() throws {
        let url = try #require(URL(string: "https://www.youtube.com/watch?v=newvideo000"))
        let request = JobRequest(url: url, kind: .single, site: .youtube, format: .m4a, destinationFolder: "/m")
        func check(_ existing: Set<String>, jobs: [DownloadJob] = [], from: [String: [String]] = [:], request: JobRequest) -> NameCheck.Verdict {
            NameCheck.check(request, predicted: "/m/A - Song.webm", itemID: "newvideo000", page: url.absoluteString, jobs: jobs,
                            files: NameCheck.Files(exists: { existing.contains($0) }, whereFrom: { from[$0] ?? [] }))
        }
        #expect(check([], request: request) == .free)
        #expect(check(["/m/A - Song.mp4", "/m/A - Song.opus"], request: request) == .free) // other extensions don't clash
        // A different video, or a file nobody knows: keep both.
        let other = try job(finished: [item("/m/A - Song.m4a", id: "othervideo0")])
        #expect(check(["/m/A - Song.m4a"], jobs: [other], request: request) == .use("A - Song [newvideo000]"))
        #expect(check(["/m/A - Song.m4a"], request: request) == .use("A - Song [newvideo000]"))
        #expect(check(["/m/A - Song.m4a", "/m/A - Song [newvideo000].m4a"], request: request) == .use("A - Song (2)"))
        // The same video: ask; with another preset: a name of its own.
        #expect(check(["/m/A - Song.m4a"], from: ["/m/A - Song.m4a": [url.absoluteString]], request: request) == .existing(file: "/m/A - Song.m4a"))
        let mine = try job(finished: [item("/m/A - Song.m4a", id: "newvideo000")])
        #expect(check(["/m/A - Song.m4a"], jobs: [mine], request: request) == .existing(file: "/m/A - Song.m4a"))
        var lossless = request
        lossless.format = .lossless
        #expect(check(["/m/A - Song.m4a"], jobs: [mine], request: lossless) == .use("A - Song (ALAC)"))
        // Another download in the queue will get this name.
        var waiting = try job(state: .queued)
        waiting.request.expectedFile = "/m/a - song"
        #expect(check([], jobs: [waiting], request: request) == .use("A - Song [newvideo000]"))
    }

    @Test func theProbeKnowsTheFileNameWithoutTheNetwork() async throws {
        let fake = try FakeYtDlp("""
        case "$*" in *--load-info-json*) echo "$@" > "$dir/args.txt"; echo "noise"; echo "/m/A - Song.webm"; exit 0;; esac
        echo '{"_type": "video", "id": "newvideo000", "title": "Song", "ext": "webm"}'
        """)
        let service = ProbeService(tools: fake.tools, network: NetworkOptions())
        let request = JobRequest(url: try #require(URL(string: "https://www.youtube.com/watch?v=newvideo000")), kind: .single, site: .youtube,
                                 format: .m4a, destinationFolder: "/m")
        var context = BuildContext(tools: fake.tools, coverHookExecutable: "/usr/bin/true", tempFolder: "/t")
        context.network.cookies = .browser("safari")
        #expect(await service.predictedFile(for: request, context: context) == nil) // not probed yet
        _ = try await service.probe(request.url, kind: .single)
        #expect(await service.predictedFile(for: request, context: context) == "/m/A - Song.webm")
        let args = try String(contentsOf: fake.folder.appending(path: "args.txt"), encoding: .utf8)
        #expect(args.contains("--simulate") && args.contains("-P /m") && !args.contains("cookies") && !args.contains("youtube.com/watch"))
    }

    // MARK: 2 the list of jobs

    @Test func nothingIsLostWhenSomeOrAllJobsCannotBeRead() async throws {
        let folder = try temporaryFolder()
        let store = JobStore(file: folder.appending(path: "jobs.json"))
        let known = try job(finished: [item("/m/a.m4a")])
        try await store.save([known])
        var text = try String(contentsOf: store.file, encoding: .utf8)
        let newer = text.replacingOccurrences(of: #""format":"m4a""#, with: #""format":"hevc""#)
        let inner = try #require(newer.range(of: #""jobs":["#)).upperBound
        text = text.replacingOccurrences(of: "]}", with: "", options: [.backwards, .anchored]) + "," + newer[inner...]
        try Data(text.utf8).write(to: store.file)
        let loaded = await store.load()
        #expect(loaded.jobs.count == 1 && loaded.unreadable.count == 1 && loaded.damagedFile == nil)
        try await store.save(loaded.jobs, keeping: loaded.unreadable)
        #expect(try String(contentsOf: store.file, encoding: .utf8).contains(#""format":"hevc""#))
        #expect(await store.load().unreadable.count == 1)

        // Cut off in the middle: set aside, and the last good list comes back.
        let whole = try Data(contentsOf: store.file)
        try whole.prefix(whole.count / 2).write(to: store.file)
        let recovered = await store.load()
        #expect(recovered.jobs.count == 1 && recovered.unreadable.count == 1)
        let damaged = try #require(recovered.damagedFile)
        #expect(try Data(contentsOf: damaged).count == whole.count / 2)
    }

    // MARK: 11 removing

    @Test func takingAJobOffTheListKeepsItsFilesInTheLibrary() async throws {
        let fake = try FakeYtDlp("exit 0")
        let paths = try freshPaths()
        let engine = DownloadEngine(settings: settings(fake, paths))
        let withFiles = try job("https://www.youtube.com/@x/videos", kind: .channel, finished: [item("/m/a.m4a"), item("/m/b.m4a", id: "bbbbbbbbbbb")])
        let without = try job(state: .failed)
        await engine.restore([withFiles, without])
        await engine.remove(withFiles.id)
        await engine.remove(without.id)
        let left = await engine.allJobs()
        #expect(left.map(\.id) == [withFiles.id])
        #expect(left.first?.hiddenFromQueue == true && left.first?.finished.count == 2)
        #expect(DuplicateCheck.check(withFiles.request.url, in: left) != .none)
        #expect(LibraryEntry.all(in: left).count == 2)
        await engine.forget(files: ["/m/a.m4a"], in: withFiles.id)
        #expect(await engine.job(withFiles.id) != nil)
        await engine.forget(files: ["/m/b.m4a"], in: withFiles.id)
        #expect(await engine.job(withFiles.id) == nil)
    }

    @Test func removingARunningListKeepsWhatItFinished() async throws {
        let fake = try FakeYtDlp("""
        trap 'exit 1' INT
        echo 'YTDLP_ITEM {"id": "a", "title": "A", "playlist_index": 1, "n_entries": 2}'
        \(FakeYtDlp.done("a", "a.m4a"))
        echo 'YTDLP_ITEM {"id": "b", "title": "B", "playlist_index": 2, "n_entries": 2}'
        sleep 30 & wait $!
        """)
        let paths = try freshPaths()
        let engine = DownloadEngine(settings: settings(fake, paths))
        let id = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/playlist?list=PLx", kind: .playlist, items: 2), title: "List")
        _ = try await waitUntil(engine, id) { $0.currentIndex == 2 }
        await engine.remove(id)
        let job = try await waitUntil(engine, id) { $0.hiddenFromQueue == true }
        #expect(job.state == .cancelled && job.finished.map(\.id) == ["a"])
    }

    // MARK: 13 logs

    @Test func logsHoldYtDlpsWordsAndNoPasswords() async throws {
        let fake = try FakeYtDlp("""
        echo 'YTDLP_ITEM {"id": "abc", "title": "Song", "playlist_index": 2, "n_entries": 3}'
        echo 'WARNING: something about http://me:hunter2@proxy.test' >&2
        i=0; while [ $i -lt 600 ]; do echo 'YTDLP_PROGRESS {"status": "downloading", "downloaded_bytes": 1}'; i=$((i+1)); done
        \(FakeYtDlp.done("abc", "song.m4a"))
        exit 0
        """)
        let paths = try freshPaths()
        var network = NetworkOptions()
        network.proxy = "http://me:hunter2@proxy.test:8080"
        let engine = DownloadEngine(settings: settings(fake, paths, network: network))
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        let job = try #require(await engine.waitForCompletion(of: id))
        let log = try #require(await engine.log(for: id)).lines
        #expect(log.first?.hasPrefix("$ ") == true && log.count == 4)
        #expect(log.contains("[item] 2 of 3: Song (abc)"))
        #expect(log.contains { $0.hasPrefix("WARNING: something about http://•••@proxy.test") })
        #expect(!log.contains { $0.contains("hunter2") } && !log.dropFirst().contains { $0.contains("YTDLP_") })
        #expect(!job.arguments.contains { $0.contains("hunter2") })
        #expect(job.arguments.contains("http://•••@proxy.test:8080"))
        #expect(ArgumentBuilder.redacted(["--password", "x", "--username=me", "--", "https://a:b@c.test/x"])
            == ["--password", "•••", "--username=•••", "--", "https://•••@c.test/x"])
    }

    // MARK: 9 usage errors

    @Test(arguments: ["yt-dlp: error: no such option: --frobnicate", "yt-dlp_macos: error: invalid rate limit \"2MB\" given"])
    func usageErrorsOfEveryYtDlpBuildAreExplained(line: String) throws {
        let diagnosis = try #require(ErrorInterpreter.diagnose(lines: ["Usage: yt-dlp_macos [OPTIONS] URL [URL...]", "", line]))
        #expect(diagnosis.kind == .other)
        #expect(!diagnosis.message.contains("error:") && diagnosis.message.count > 10)
    }

    // MARK: 15 smaller ones

    @Test func aPausedJobKeepsItsPartialFolderWhenTheSettingMoves() async throws {
        let fake = try FakeYtDlp("""
        trap 'exit 1' INT
        echo 'YTDLP_ITEM {"id": "x", "title": "X"}'
        sleep 30 & wait $!
        """)
        var paths = try freshPaths()
        let engine = DownloadEngine(settings: settings(fake, paths))
        let id = await engine.enqueue(singleRequest(paths), title: "X")
        _ = try await waitUntil(engine, id) { $0.currentIndex == 1 }
        await engine.pause(id)
        _ = try await waitUntil(engine, id) { $0.state == .paused }
        let first = paths.partialFolder(forJob: id)
        #expect(FileManager.default.fileExists(atPath: first.path))
        paths.partialFiles = try temporaryFolder()
        await engine.update(settings(fake, paths))
        await engine.resume(id)
        let job = try await waitUntil(engine, id) { $0.state.isRunning && !$0.arguments.isEmpty }
        #expect(job.arguments.contains("temp:\(first.path)"))
        await engine.remove(id)
        _ = try await waitUntilRemoved(engine, id)
        #expect(!FileManager.default.fileExists(atPath: first.path))
    }

    @Test func aTamperedPartialFolderIsNeverDeleted() async throws {
        let fake = try FakeYtDlp("exit 0")
        let precious = try temporaryFolder()
        var job = try job(state: .failed)
        job.partialFolder = precious.path
        let engine = DownloadEngine(settings: settings(fake, try freshPaths()))
        await engine.restore([job])
        await engine.remove(job.id)
        #expect(FileManager.default.fileExists(atPath: precious.path))
    }

    @Test func retryFailedItemsAsksOnlyForThoseAndIgnoresStopAfter() async throws {
        let fake = try FakeYtDlp("""
        echo "$@" >> "$dir/args.txt"
        case "$*" in *'^(c)$'*)
        echo 'YTDLP_ITEM {"id": "c", "title": "C", "playlist_index": 3, "n_entries": 9}'
        \(FakeYtDlp.done("c", "c.m4a"))
        exit 0;; esac
        \(FakeYtDlp.done("a", "a.m4a"))
        \(FakeYtDlp.done("b", "b.m4a"))
        echo 'ERROR: [youtube] c: Unable to download webpage: HTTP Error 404: Not Found' >&2
        exit 101
        """)
        let paths = try freshPaths()
        let engine = DownloadEngine(settings: settings(fake, paths))
        var request = singleRequest(paths, url: "https://www.youtube.com/playlist?list=PLx", kind: .playlist, items: 9)
        request.options.filters.maxDownloads = 2
        let id = await engine.enqueue(request, title: "List")
        let first = try #require(await engine.waitForCompletion(of: id))
        #expect(first.finished.count == 2 && first.failures.map(\.itemID) == ["c"])
        await engine.retry(id)
        let second = try await waitUntil(engine, id) { $0.state == .done && $0.finished.count == 3 }
        #expect(second.failures.isEmpty && second.retryIDs == nil)
        let runs = try String(contentsOf: fake.folder.appending(path: "args.txt"), encoding: .utf8).split(separator: "\n")
        #expect(runs.first?.contains("--max-downloads 2") == true)
        #expect(runs.last?.contains("--max-downloads") == false)
    }

    @Test func countsKnowPicksArchivesAndListsOfLists() throws {
        var job = try job("https://www.youtube.com/@x/videos", kind: .channel)
        job.totalCount = 243
        job.request.options.filters.selectedIDs = (1...10).map(String.init)
        #expect(job.targetCount == 10)
        var releases = try self.job("https://www.youtube.com/@x/releases", kind: .artistReleases)
        releases.totalCount = 12
        releases.finished = (1...12).map { item("/m/\($0).m4a", id: "id\($0)") }
        releases.state = .downloading
        #expect(releases.targetCount == nil && releases.currentNumber == nil && (releases.overallFraction ?? 0) < 1)
    }

    @Test func picksInTheArchiveAreCountedOnlyAmongThePicks() async throws {
        let fake = try FakeYtDlp("exit 0")
        let paths = try freshPaths()
        let engine = DownloadEngine(settings: settings(fake, paths))
        var request = singleRequest(paths, url: "https://www.youtube.com/@x/videos", kind: .channel, items: 210)
        let all = (0..<210).map { "video\($0)" }
        request.options.filters.selectedIDs = Array(all.prefix(10))
        try FileManager.default.createDirectory(atPath: request.destinationFolder, withIntermediateDirectories: true)
        try all.dropFirst(10).map { "youtube \($0)" }.joined(separator: "\n").write(toFile: request.archiveFile, atomically: true, encoding: .utf8)
        let id = await engine.enqueue(request, title: "X", expectedEntryIDs: all)
        let job = try #require(await engine.waitForCompletion(of: id))
        #expect(job.alreadyInArchive == 0 && job.targetCount == 10)
    }

    /// Only names are checked here; nothing is ever deleted.
    @Test(arguments: [("/Users/me", false), ("/Users", false), ("/", false), ("/Users/me/smoke", false), ("/Users/me/Music", false), ("smoke-home", false),
                      ("", false), ("/Users/me/project/build/shots", false), ("/Users/me/project/build/smoke-home", true),
                      ("/Users/me/project/build/smoke-home/..", false)])
    func onlyATestHomeMayBeEmptied(path: String, allowed: Bool) {
        #expect(AppPaths.isDisposableHome(path, userHome: URL(filePath: "/Users/me", directoryHint: .isDirectory)) == allowed, "\(path)")
    }

    // MARK: 12 dropped files

    @Test func onlyLinkFilesAreOpenedWhenDropped() throws {
        let folder = try temporaryFolder()
        let song = folder.appending(path: "song.m4a"), list = folder.appending(path: "list.txt"), huge = folder.appending(path: "huge.txt")
        try Data("https://youtu.be/BHcfpV8vUZU".utf8).write(to: song)
        try Data("https://youtu.be/BHcfpV8vUZU\nhttps://vimeo.com/1".utf8).write(to: list)
        try Data(repeating: 0x61, count: LinkExtractor.linkFileLimit + 1).write(to: huge)
        #expect(LinkExtractor.links(fromFileAt: song).isEmpty)
        #expect(LinkExtractor.links(fromFileAt: list).count == 2)
        #expect(LinkExtractor.links(fromFileAt: huge).isEmpty)
        #expect(LinkExtractor.links(fromFileAt: folder).isEmpty)
    }

    // MARK: 7 cancelled helpers

    @Test func cancellingStopsTheProgram() async throws {
        let marker = try temporaryFolder().appending(path: "pid")
        let task = Task {
            try await ProcessRunner.run(URL(filePath: "/bin/sh"), arguments: ["-c", "echo $$ > '\(marker.path)'; exec sleep 60"])
        }
        var pid: pid_t?
        for _ in 0..<100 where pid == nil {
            try await Task.sleep(for: .milliseconds(30))
            pid = (try? String(contentsOf: marker, encoding: .utf8)).flatMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        let child = try #require(pid)
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
        #expect(kill(child, 0) != 0)
    }
}

@Suite("M4 review: filters and typing")
struct ReviewM4InputTests {
    private func request(_ url: String, _ kind: LinkKind) throws -> JobRequest {
        JobRequest(url: try #require(URL(string: url)), kind: kind, site: .youtube, format: .m4a, destinationFolder: "/m", itemCount: 3)
    }

    private let context = BuildContext(tools: ToolPaths(ytDlp: "y", ffmpeg: "f", ffprobe: "p", deno: "d"), coverHookExecutable: "c", tempFolder: "/t")

    private func filters(_ request: JobRequest) throws -> [String] {
        let arguments = try ArgumentBuilder.arguments(for: request, context: context)
        return arguments.indices.filter { arguments[$0] == "--match-filters" }.map { arguments[$0 + 1] }
    }

    // MARK: 8 Releases and Playlists tabs

    @Test func pickedAlbumsBringTheirTracks() throws {
        var releases = try request("https://www.youtube.com/@x/releases", .artistReleases)
        releases.options.filters.selectedIDs = ["OLAK5uy_a", "OLAK5uy_b"]
        #expect(try filters(releases) == ["id~='^(OLAK5uy_a|OLAK5uy_b)$'", "playlist_id~='^(OLAK5uy_a|OLAK5uy_b)$'"])
        releases.options.filters.minDuration = 60
        #expect(try filters(releases) == ["id~='^(OLAK5uy_a|OLAK5uy_b)$'", "duration>=60&playlist_id~='^(OLAK5uy_a|OLAK5uy_b)$'"])
        releases.options.filters.selectedIDs = nil
        #expect(try filters(releases) == ["!formats", "duration>=60"])
        var playlists = try request("https://www.youtube.com/@x/playlists", .channel)
        playlists.options.filters.selectedIDs = ["PLa"]
        #expect(try filters(playlists).count == 2 && playlists.isListOfLists)
        var videos = try request("https://www.youtube.com/@x/videos", .channel)
        videos.options.filters.selectedIDs = ["a"]
        videos.options.filters.minDuration = 60
        #expect(try filters(videos) == ["duration>=60&id~='^(a)$'"] && !videos.isListOfLists)
    }

    // MARK: 9 typing

    @Test(arguments: [("2M", "2M"), ("500k", "500K"), ("2MB", "2M"), ("2 MB/s", "2M"), ("2,5M", "2.5M"), ("1.5MiB/s", "1.5M"), ("100000", "100000"),
                      ("2", nil), ("abc", nil), ("2X", nil), ("", nil), ("-2M", nil), ("2M 3M", nil)] as [(String, String?)])
    func speedLimits(text: String, expected: String?) {
        #expect(InputCheck.rateLimit(text) == expected)
    }

    @Test(arguments: [("socks5://127.0.0.1:1080", "socks5://127.0.0.1:1080"), ("127.0.0.1:8080", "http://127.0.0.1:8080"),
                      ("http://me:pw@proxy.test:3128/", "http://me:pw@proxy.test:3128/"), ("ftp://x", nil), ("two words", nil), ("http://", nil), ("", nil)] as [(String, String?)])
    func proxies(text: String, expected: String?) {
        #expect(InputCheck.proxy(text) == expected)
    }

    @Test(arguments: [("%(title)s", true), ("%(artist&{} - |)s%(title).150B.%(ext)s", true), ("100%% %(title)s", true), ("%(upload_date>%Y-%m-%d)s %(title)s", true),
                      ("%(playlist_index)03d - %(title)s", true), ("%(title)", false), ("%title", false), ("My file", false), ("%(title)z", false), ("%(title", false)])
    func templates(text: String, fine: Bool) {
        #expect((InputCheck.templateProblem(text) == nil) == fine, "\(text)")
    }

    @Test func mistypedSettingsNeverReachYtDlp() throws {
        var request = try request("https://www.youtube.com/watch?v=abcdefghijk", .single)
        request.options.customTemplate = "%(title"
        var context = context
        context.network.rateLimit = "fast"
        context.network.proxy = "two words"
        let arguments = try ArgumentBuilder.arguments(for: request, context: context)
        #expect(!arguments.contains("--limit-rate") && !arguments.contains("--proxy") && !arguments.contains { $0.hasPrefix("%(title.") })
    }

    @Test func cookiesOnlyFromBrowsersYtDlpCanRead() {
        var network = NetworkOptions()
        network.cookies = .browser("firefox")
        #expect(ArgumentBuilder.networkArguments(network).contains("firefox"))
        network.cookies = .browser("arc")
        #expect(ArgumentBuilder.networkArguments(network).isEmpty)
    }

    /// Seen in the app on 2026-11-30 (yt-dlp 2026.11.23).
    @Test func unavailableVideosAreExplained() {
        #expect(ErrorInterpreter.diagnose(line: "ERROR: [youtube] aaaaaaaaaaa: This video is unavailable")?.kind == .unavailable)
    }

    @Test func aMissingTabIsNamedCorrectly() throws {
        let videos = try #require(ErrorInterpreter.diagnose(line: "ERROR: [youtube:tab] @x: This channel does not have a videos tab"))
        #expect(videos.title == "No Videos tab" && videos.action == .useReleasesTab)
        let releases = try #require(ErrorInterpreter.diagnose(line: "ERROR: [youtube:tab] @x: This channel does not have a releases tab"))
        #expect(releases.title == "No Releases tab" && releases.message.contains("Releases") && releases.action == .none)
        let live = try #require(ErrorInterpreter.diagnose(line: "ERROR: [youtube:tab] @x: This channel does not have a streams tab"))
        #expect(live.title == "No Live tab")
    }

    // MARK: 14 and 15

    @Test func expectedQualityOfLists() throws {
        var list = try request("https://www.youtube.com/@x/videos", .channel)
        #expect(QualityVerdict.expected(for: list) == .noReencode(codec: "AAC", kbps: nil))
        list.format = .mp3
        #expect(QualityVerdict.expected(for: list).isReencode)
        list.site = .bandcamp
        #expect(QualityVerdict.expected(for: list) == .unknown)
    }

    @Test func aKilledDenoIsNotAnOutdatedYtDlp() {
        let killed = [
            #"WARNING: [youtube] [jsc] Error solving 2 challenge requests using "deno" provider: Error running deno process (returncode: -9)"#,
            "WARNING: [youtube] BHcfpV8vUZU: n challenge solving failed: Some formats may be missing.",
            "ERROR: [youtube] BHcfpV8vUZU: Requested format is not available. Use --list-formats",
        ]
        #expect(ErrorInterpreter.diagnose(lines: killed)?.kind == .jsRuntimeMissing)
    }
}
