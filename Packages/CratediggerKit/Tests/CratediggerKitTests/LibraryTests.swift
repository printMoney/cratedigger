import Foundation
import Testing
@testable import CratediggerKit

@Suite("JobStore")
struct JobStoreTests {
    func job(_ url: String, state: DownloadJob.State, finishedAt: Date? = nil, items: Int = 0) -> DownloadJob {
        var job = DownloadJob(request: JobRequest(url: URL(string: url)!, kind: .single, site: .youtube, format: .m4a, destinationFolder: "/M"),
                              title: "T", createdAt: Date(timeIntervalSince1970: 1_790_000_000))
        job.state = state
        job.finishedAt = finishedAt
        job.finished = (0..<items).map { FinishedItem(id: "i\($0)", title: "I", filepath: "/M/\($0).m4a", ext: "m4a", sourceAudioCodec: "mp4a.40.2", badge: "No re-encode", isReencode: false, playable: nil) }
        return job
    }

    @Test func savesAndLoadsEveryJobField() async throws {
        let store = JobStore(file: try freshPaths().applicationSupport.appending(path: "jobs.json"))
        #expect(await store.load().jobs.isEmpty)
        var saved = job("https://www.youtube.com/watch?v=abcdefghijk", state: .done, finishedAt: Date(timeIntervalSince1970: 1_790_000_100), items: 2)
        saved.diagnosis = Diagnosis(kind: .unavailable, line: "ERROR: [youtube] x: Private video", extractor: "youtube", itemID: "x")
        saved.arguments = ["--newline", "--", "https://www.youtube.com/watch?v=abcdefghijk"]
        try await store.save([saved, job("https://x.test/a", state: .queued)])
        let loaded = await store.load().jobs
        #expect(loaded.count == 2)
        #expect(loaded.first == saved.forDisk)
    }

    @Test func oneUnreadableJobDoesNotLoseTheRest() async throws {
        let paths = try freshPaths()
        let file = paths.applicationSupport.appending(path: "jobs.json")
        let store = JobStore(file: file)
        try await store.save([job("https://x.test/a", state: .queued), job("https://x.test/b", state: .done)])
        var text = try String(contentsOf: file, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"state\":\"queued\"", with: "\"state\":\"teleporting\"")
        try text.write(to: file, atomically: true, encoding: .utf8)
        #expect(await store.load().jobs.map(\.request.url.absoluteString) == ["https://x.test/b"])
        // A damaged file is set aside and the last good list comes back.
        try Data("garbage".utf8).write(to: file)
        let recovered = await store.load()
        #expect(recovered.jobs.map(\.request.url.absoluteString) == ["https://x.test/b"] && recovered.unreadable.count == 1)
        #expect(recovered.damagedFile.map { FileManager.default.fileExists(atPath: $0.path) } == true)
    }
}

@Suite("DuplicateCheck")
struct DuplicateCheckTests {
    let store = JobStoreTests()

    @Test func queuedLinksAreFocusedAndFinishedOnesAsked() {
        let url = URL(string: "https://www.youtube.com/watch?v=abcdefghijk")!
        let running = store.job(url.absoluteString, state: .downloading)
        #expect(DuplicateCheck.check(url, in: [running]) == .inQueue(running.id))
        let older = store.job(url.absoluteString, state: .done, finishedAt: Date(timeIntervalSince1970: 1_790_000_000), items: 1)
        let newer = store.job(url.absoluteString, state: .done, finishedAt: Date(timeIntervalSince1970: 1_790_100_000), items: 1)
        #expect(DuplicateCheck.check(url, in: [older, newer]) == .downloaded(newer.id, Date(timeIntervalSince1970: 1_790_100_000)))
        // Another preset of the same link is not a duplicate; failed or empty jobs don't count.
        #expect(DuplicateCheck.check(url, format: .mp3, in: [newer]) == .none)
        #expect(DuplicateCheck.check(url, in: [store.job(url.absoluteString, state: .failed), store.job(url.absoluteString, state: .done)]) == .none)
        #expect(DuplicateCheck.check(URL(string: "https://x.test/other")!, in: [running]) == .none)
    }
}

@Suite("Library list")
struct LibraryEntryTests {
    private func job(_ state: DownloadJob.State, kind: LinkKind = .channel, finished: [FinishedItem]) throws -> DownloadJob {
        let url = kind.isCollection ? "https://www.youtube.com/@x/videos" : "https://www.youtube.com/watch?v=abcdefghijk"
        let request = JobRequest(url: try #require(URL(string: url)), kind: kind, site: .youtube, format: .m4a, destinationFolder: "/tmp/Music/X")
        var job = DownloadJob(request: request, title: "X")
        job.state = state
        job.finished = finished
        return job
    }

    private func item(_ path: String, page: String? = nil, artist: String? = nil, tagTitle: String? = nil) -> FinishedItem {
        FinishedItem(id: "abcdefghijk", title: "Raw upload title", filepath: path, ext: "m4a", sourceAudioCodec: "mp4a.40.2",
                     badge: "No re-encode", isReencode: false, playable: nil, page: page, size: 1234, artist: artist, tagTitle: tagTitle)
    }

    @Test func listsEveryFinishedFileWhateverBecameOfTheJob() throws {
        let file = item("/tmp/Music/X/a.m4a")
        for state in [DownloadJob.State.done, .cancelled, .paused, .failed, .downloading] {
            #expect(LibraryEntry.all(in: [try job(state, finished: [file])]).count == 1, "\(state)")
        }
        #expect(LibraryEntry.all(in: [try job(.failed, finished: [])]).isEmpty)
    }

    @Test func tagsNameTheRowAndTheFileNameIsTheFallback() throws {
        let tagged = try #require(LibraryEntry.all(in: [try job(.done, finished: [item("/tmp/Music/X/243 - A - B.m4a", artist: "Artist", tagTitle: "Title")])]).first)
        #expect(tagged.title == "Title" && tagged.artist == "Artist")
        #expect(tagged.kind == "Music" && tagged.format == "M4A" && tagged.size == 1234 && tagged.folder == "X")
        let plain = try #require(LibraryEntry.all(in: [try job(.done, finished: [item("/tmp/Music/X/243 - Grupo Raro - Noche - Live.m4a")])]).first)
        #expect(plain.title == "Noche - Live" && plain.artist == "Grupo Raro")
        let bare = try #require(LibraryEntry.all(in: [try job(.done, finished: [item("/tmp/Music/X/Interlude.m4a")])]).first)
        #expect(bare.title == "Interlude" && bare.artist == "")
        #expect(tagged.matches("artist") && tagged.matches("TITLE") && tagged.matches("243") && !tagged.matches("zzz") && tagged.matches(""))
    }

    @Test func downloadAgainUsesTheItemsOwnPageAndOnlyWebLinks() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/library-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: "a.m4a")
        try Data("x".utf8).write(to: file)
        let own = "https://www.youtube.com/watch?v=ownpage0000"
        let channel = try job(.done, finished: [])
        #expect(item(file.path, page: own).redownloadURL(in: channel)?.absoluteString == own)
        // A list's link is never used (the video ID is), and only http(s) counts: any program can write Where from.
        #expect(item(file.path).redownloadURL(in: channel)?.absoluteString == "https://www.youtube.com/watch?v=abcdefghijk")
        WhereFroms.set(["file:///etc/passwd", "javascript:alert(1)", "--exec=ls", "https://example.com/page"], on: file.path)
        #expect(item(file.path).redownloadURL(in: channel)?.absoluteString == "https://example.com/page")
        #expect(item(file.path, page: "file:///etc/passwd").redownloadURL(in: channel)?.absoluteString == "https://example.com/page")
        let single = try job(.done, kind: .single, finished: [])
        #expect(item("/tmp/missing.m4a").redownloadURL(in: single) == single.request.url)
    }

    @Test func theEngineRecordsPageSizeDateAndTags() async throws {
        let fake = try FakeYtDlp("""
        echo 'YTDLP_ITEM {"id": "abc", "title": "Song", "webpage_url": "https://www.youtube.com/watch?v=ownpage0000"}'
        printf 'twelve bytes' > "$dir/song.m4a"
        echo "YTDLP_DONE {\\"id\\": \\"abc\\", \\"title\\": \\"Song\\", \\"filepath\\": \\"$dir/song.m4a\\", \\"ext\\": \\"m4a\\", \\"acodec\\": \\"mp4a.40.2\\"}"
        exit 0
        """)
        let ffprobe = fake.folder.appending(path: "ffprobe")
        try "#!/bin/sh\necho '{\"format\": {\"tags\": {\"TITLE\": \"Tidy Song\", \"artist\": \"Somebody\"}}, \"streams\": []}'\n"
            .write(to: ffprobe, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: ffprobe.path)
        let paths = try freshPaths()
        let engine = DownloadEngine(settings: EngineSettings(
            tools: ToolPaths(ytDlp: fake.tools.ytDlp, ffmpeg: "/usr/bin/true", ffprobe: ffprobe.path, deno: "/usr/bin/true"),
            paths: paths, coverHookExecutable: "/usr/bin/true", hardwareAV1: false))
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        let job = try await waitUntil(engine, id) { $0.state == .done && $0.finished.first?.artist != nil }
        let item = try #require(job.finished.first)
        #expect(item.artist == "Somebody" && item.tagTitle == "Tidy Song")
        #expect(item.page == "https://www.youtube.com/watch?v=ownpage0000")
        #expect(item.size == 12)
        #expect(item.finishedAt != nil)
        // Jobs saved before these fields existed still load.
        let old = Data(#"{"id":"a","title":"A","filepath":"/tmp/a.m4a","isReencode":false}"#.utf8)
        #expect(try JSONDecoder().decode(FinishedItem.self, from: old).page == nil)
    }
}
