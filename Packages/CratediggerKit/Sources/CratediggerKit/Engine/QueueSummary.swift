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
        let parts = [(running, "downloading"), (queued, "queued"), (paused, "paused")]
            .filter { $0.0 > 0 }.map { "\($0.0.formatted()) \($0.1)" }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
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
            let reason = new.diagnosis?.message ?? "Open Cratedigger to see why."
            guard new.finished.isEmpty else {
                return DownloadNotice(kind: .failed, jobID: new.id, title: "“\(new.title)” stopped early", body: "\(reason) \(files(new)).")
            }
            return DownloadNotice(kind: .failed, jobID: new.id, title: "Couldn't download “\(new.title)”", body: reason)
        default:
            return nil
        }
    }

    private static func summary(_ job: DownloadJob) -> String {
        if job.finished.isEmpty {
            return job.alreadyInArchive > 0 ? "Up to date: nothing new." : "Nothing was downloaded."
        }
        if job.finished.count == 1, (job.targetCount ?? 1) <= 1, job.failures.isEmpty {
            return ["Downloaded", job.finished[0].badge].compactMap { $0 }.joined(separator: " · ")
        }
        var parts = [files(job)]
        if !job.failures.isEmpty { parts.append("\(job.failures.count.formatted()) failed") }
        return parts.joined(separator: " · ")
    }

    private static func files(_ job: DownloadJob) -> String {
        job.finished.count == 1 ? "1 file downloaded" : "\(job.finished.count.formatted()) files downloaded"
    }
}
