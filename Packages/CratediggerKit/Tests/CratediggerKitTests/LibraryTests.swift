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
        #expect(await store.load().isEmpty)
        var saved = job("https://www.youtube.com/watch?v=abcdefghijk", state: .done, finishedAt: Date(timeIntervalSince1970: 1_790_000_100), items: 2)
        saved.diagnosis = Diagnosis(kind: .unavailable, line: "ERROR: [youtube] x: Private video", extractor: "youtube", itemID: "x")
        saved.arguments = ["--newline", "--", "https://www.youtube.com/watch?v=abcdefghijk"]
        try await store.save([saved, job("https://x.test/a", state: .queued)])
        let loaded = await store.load()
        #expect(loaded.count == 2)
        #expect(loaded.first == saved)
    }

    @Test func oneUnreadableJobDoesNotLoseTheRest() async throws {
        let paths = try freshPaths()
        let file = paths.applicationSupport.appending(path: "jobs.json")
        let store = JobStore(file: file)
        try await store.save([job("https://x.test/a", state: .queued), job("https://x.test/b", state: .done)])
        var text = try String(contentsOf: file, encoding: .utf8)
        text = text.replacingOccurrences(of: "\"state\":\"queued\"", with: "\"state\":\"teleporting\"")
        try text.write(to: file, atomically: true, encoding: .utf8)
        #expect(await store.load().map(\.request.url.absoluteString) == ["https://x.test/b"])
        try Data("garbage".utf8).write(to: file)
        #expect(await store.load().isEmpty)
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
