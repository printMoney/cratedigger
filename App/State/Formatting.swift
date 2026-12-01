import CratediggerKit
import Foundation

enum Format {
    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file))
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        bytes(Int64(bytesPerSecond)) + "/s"
    }

    /// "45 s left", "2 min left", "1 h 5 min left".
    static func timeLeft(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds) s left" }
        if seconds < 3600 { return "\(Int((Double(seconds) / 60).rounded(.up))) min left" }
        return "\(seconds / 3600) h \((seconds % 3600) / 60) min left"
    }

    /// "3:06", "1:02:03".
    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func count(_ number: Int, _ noun: String) -> String {
        "\(number.formatted()) \(noun)\(number == 1 ? "" : "s")"
    }
}

extension DownloadJob {
    var isMusic: Bool { request.format.mode == .music }

    /// Stays on the list until it is dealt with or dismissed, not just today.
    var needsAttention: Bool {
        state == .failed || state == .cancelled
            || (state == .done && (!failures.isEmpty || finished.contains { $0.playable == false }))
    }

    var canRetry: Bool { state == .failed || state == .cancelled || (state == .done && !failures.isEmpty) }
    var retryTitle: String { state == .done ? "Retry Failed Items" : "Retry" }

    /// One line under the title: what is happening right now (SPEC §14 queue rows).
    var statusLine: String {
        switch state {
        case .queued:
            if let resumeAt, resumeAt > Date() {
                let when = resumeAt.formatted(.relative(presentation: .named))
                return diagnosis?.kind == .rateLimited ? "Rate-limited by YouTube · continues \(when) at Gentle pace" : "Trying again \(when)"
            }
            return "Waiting"
        case .downloading:
            var parts: [String] = []
            if let total = targetCount, total > 1, let number = currentNumber {
                parts.append("Downloading \(number.formatted()) of \(total.formatted())")
            } else if let fraction {
                parts.append("Downloading · \(Int(fraction * 100)) %")
            } else {
                parts.append(activity ?? "Downloading")
            }
            if targetCount == nil, request.isListOfLists, !finished.isEmpty { parts.append("\(finished.count.formatted()) done") }
            if let speed, speed > 0 { parts.append(Format.speed(speed)) }
            if let eta, eta > 0 { parts.append(Format.timeLeft(eta)) }
            return parts.joined(separator: " · ")
        case .processing:
            let step = (activity ?? "Processing") + "…"
            if let total = targetCount, total > 1, let number = currentNumber { return "\(number) of \(total) · \(step)" }
            return step
        case .paused:
            return "Paused"
        case .done:
            if finished.count == 1, (targetCount ?? 1) <= 1, failures.isEmpty {
                return finished[0].playable == false ? "QuickTime can't play this file" : finished[0].badge ?? "Done"
            }
            var parts = [Format.count(finished.count, "file") + " downloaded"]
            if alreadyInArchive > 0 { parts.append("\(alreadyInArchive.formatted()) already there") }
            if skipped > 0 { parts.append("\(skipped.formatted()) skipped") }
            if !failures.isEmpty { parts.append("\(failures.count.formatted()) failed") }
            return parts.joined(separator: " · ")
        case .failed:
            let reason = diagnosis.map { "\($0.title): \($0.message)" } ?? "Failed"
            return finished.isEmpty ? reason : "\(reason) · \(Format.count(finished.count, "file")) downloaded"
        case .cancelled:
            return finished.isEmpty ? "Cancelled" : "Cancelled · \(Format.count(finished.count, "file")) downloaded"
        }
    }
}

extension OutputFormat {
    /// "Download as M4A".
    var shortName: String {
        switch self {
        case .m4a: "M4A"
        case .originalAudio: "Original Audio"
        case .mp3: "MP3"
        case .lossless: "ALAC"
        case .mp4: "MP4"
        case .originalVideo: "Original Video"
        }
    }
}

extension Pace {
    /// Labels for the pace pickers (Settings ▸ Network and the Options sheet).
    var displayName: String {
        switch self {
        case .automatic: "Automatic (Balanced above 50 items)"
        case .fast: "Fast"
        case .balanced: "Balanced"
        case .gentle: "Gentle (fewer bot checks)"
        }
    }
}
