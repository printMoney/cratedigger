import Foundation
import Testing
@testable import CratediggerKit

@Suite("Queue sections")
struct QueueSectionsTests {
    private static let now = Date(timeIntervalSince1970: 1_796_000_000)

    private func job(_ title: String, _ state: DownloadJob.State, hoursAgo: Double = 1, change: (inout DownloadJob) -> Void = { _ in }) throws -> DownloadJob {
        let request = JobRequest(url: try #require(URL(string: "https://www.youtube.com/watch?v=abcdefghijk")), kind: .single, site: .youtube,
                                 format: .m4a, destinationFolder: "/m")
        var job = DownloadJob(request: request, title: title, createdAt: Self.now.addingTimeInterval(-hoursAgo * 3600))
        job.state = state
        if state.isFinished { job.finishedAt = job.createdAt }
        change(&job)
        return job
    }

    private func item(playable: Bool? = nil) -> FinishedItem {
        FinishedItem(id: "x", title: "x", filepath: "/m/x.mp4", isReencode: false, playable: playable)
    }

    @Test func everyJobIsListedOnceInTheRightPlace() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let jobs = [
            try job("running", .downloading), try job("processing", .processing), try job("paused", .paused),
            try job("waiting for the limit", .queued) { $0.resumeAt = Self.now }, try job("waiting", .queued),
            try job("old failure", .failed, hoursAgo: 500), try job("cancelled", .cancelled, hoursAgo: 2),
            try job("done with problems", .done, hoursAgo: 400) { $0.failures = [ItemFailure(itemID: "a", diagnosis: Diagnosis(kind: .other, line: "ERROR: x"))] },
            try job("not playable", .done, hoursAgo: 300) { $0.finished = [self.item(playable: false)] },
            try job("done today", .done, hoursAgo: 0.2) { $0.finished = [self.item()] }, try job("done earlier today", .done, hoursAgo: 0.5),
            try job("done yesterday", .done, hoursAgo: 30), try job("taken off", .failed) { $0.hiddenFromQueue = true },
        ]
        let sections = QueueSections(jobs, calendar: calendar, now: Self.now)
        #expect(sections.active.map(\.title) == ["running", "processing", "paused", "waiting for the limit"])
        #expect(sections.queued.map(\.title) == ["waiting"])
        #expect(sections.unfinished.map(\.title) == ["cancelled", "not playable", "done with problems", "old failure"])
        #expect(sections.finishedToday.map(\.title) == ["done today", "done earlier today"])
        #expect(!sections.isEmpty && sections.all.count == 11)
        #expect(QueueSections([jobs[11], jobs[12]], calendar: calendar, now: Self.now).isEmpty)
    }

    @Test func whatCanBeDoneWithAJob() throws {
        #expect(try job("", .downloading).canPause && job("", .queued).canPause && !job("", .paused).canPause && !job("", .done).canPause)
        #expect(try job("", .failed).canRetry && job("", .cancelled).canRetry && !job("", .done).canRetry && !job("", .downloading).canRetry)
    }
}
