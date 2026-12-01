import Foundation

/// The whole queue in a few numbers (menu bar icon and panel, Dock).
public struct QueueSummary: Sendable, Equatable {
    public var running = 0
    public var queued = 0
    public var paused = 0
    /// 0…1 over everything that runs or waits; nil when nothing does.
    public var fraction: Double?

    public var active: Int { running + queued }

    public init(_ jobs: [DownloadJob]) {
        let listed = jobs.filter { $0.hiddenFromQueue != true }
        running = listed.count { $0.state.isRunning }
        queued = listed.count { $0.state == .queued }
        paused = listed.count { $0.state == .paused }
        let working = listed.filter { $0.state.isRunning || $0.state == .queued }
        if !working.isEmpty {
            fraction = working.reduce(0) { $0 + min(max($1.overallFraction ?? 0, 0), 1) } / Double(working.count)
        }
    }

    /// "2 downloading · 3 queued · 1 paused", or nil when there is nothing to say.
    public var text: String? {
        var parts: [String] = []
        if running > 0 { parts.append(localized("\(running) downloading")) }
        if queued > 0 { parts.append(localized("\(queued) queued")) }
        if paused > 0 { parts.append(localized("\(paused) paused")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The queue as the window lists it (SPEC §14).
public struct QueueSections: Sendable, Equatable {
    public var active: [DownloadJob] = []
    public var queued: [DownloadJob] = []
    /// Failed, cancelled or finished with problems: listed until dealt with.
    public var unfinished: [DownloadJob] = []
    public var finishedToday: [DownloadJob] = []

    public var isEmpty: Bool { active.isEmpty && queued.isEmpty && unfinished.isEmpty && finishedToday.isEmpty }
    /// In the order they are shown.
    public var all: [DownloadJob] { active + queued + unfinished + finishedToday }

    public init(_ jobs: [DownloadJob], calendar: Calendar = .current, now: Date = Date()) {
        for job in jobs where job.hiddenFromQueue != true {
            if job.state.isRunning || job.state == .paused || (job.state == .queued && job.resumeAt != nil) {
                active.append(job)
            } else if job.state == .queued {
                queued.append(job)
            } else if job.needsAttention {
                unfinished.append(job)
            } else if calendar.isDate(job.finishedAt ?? job.createdAt, inSameDayAs: now) {
                finishedToday.append(job)
            }
        }
        let newestFirst: (DownloadJob, DownloadJob) -> Bool = { ($0.finishedAt ?? $0.createdAt) > ($1.finishedAt ?? $1.createdAt) }
        unfinished.sort(by: newestFirst)
        finishedToday.sort(by: newestFirst)
    }
}

public extension DownloadJob {
    /// Stays on the list until it is dealt with or dismissed, not just today.
    var needsAttention: Bool {
        state == .failed || state == .cancelled || (state == .done && (!failures.isEmpty || finished.contains { $0.playable == false }))
    }

    var canRetry: Bool { state == .failed || state == .cancelled || (state == .done && !failures.isEmpty) }
    var canPause: Bool { state.isRunning || state == .queued }
}

/// Something worth telling while the user is elsewhere (SPEC §14 Notifications).
public struct DownloadNotice: Sendable, Equatable {
    public enum Kind: String, Sendable {
        case finished, failed
    }

    public var kind: Kind
    public var jobID: UUID
    public var title: String
    public var body: String

    /// From one state of a job to the next: only the step into "done" or "failed" counts.
    public static func between(_ old: DownloadJob?, _ new: DownloadJob) -> DownloadNotice? {
        guard let old, !old.state.isFinished else { return nil }
        switch new.state {
        case .done:
            return DownloadNotice(kind: .finished, jobID: new.id, title: new.title, body: summary(new))
        case .failed:
            let reason = new.diagnosis?.message ?? localized("Open Cratedigger to see why.")
            guard new.finished.isEmpty else {
                return DownloadNotice(kind: .failed, jobID: new.id, title: localized("“\(new.title)” stopped early"), body: "\(reason) \(files(new)).")
            }
            return DownloadNotice(kind: .failed, jobID: new.id, title: localized("Couldn't download “\(new.title)”"), body: reason)
        default:
            return nil
        }
    }

    private static func summary(_ job: DownloadJob) -> String {
        if job.finished.isEmpty {
            return job.alreadyInArchive > 0 ? localized("Up to date: nothing new.") : localized("Nothing was downloaded.")
        }
        if job.finished.count == 1, (job.targetCount ?? 1) <= 1, job.failures.isEmpty {
            return [localized("Downloaded"), job.finished[0].badge].compactMap { $0 }.joined(separator: " · ")
        }
        var parts = [files(job)]
        if !job.failures.isEmpty { parts.append(localized("\(job.failures.count) failed")) }
        return parts.joined(separator: " · ")
    }

    private static func files(_ job: DownloadJob) -> String {
        job.finished.count == 1 ? localized("1 file downloaded") : localized("\(job.finished.count) files downloaded")
    }
}
