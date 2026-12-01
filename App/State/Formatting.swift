import CratediggerKit
import Foundation

/// A text for the user that isn't a SwiftUI literal, from the String Catalog
/// (Resources/Localizable.xcstrings; `scripts/strings.sh` updates it).
func localized(_ text: String.LocalizationValue) -> String {
    String(localized: text)
}

enum Format {
    static func bytes(_ count: Int64) -> String {
        count.formatted(.byteCount(style: .file))
    }

    static func speed(_ bytesPerSecond: Double) -> String {
        localized("\(bytes(Int64(bytesPerSecond)))/s")
    }

    /// "45 s left", "2 min left", "1 h 5 min left".
    static func timeLeft(_ seconds: Int) -> String {
        if seconds < 60 { return localized("\(seconds) s left") }
        if seconds < 3600 { return localized("\(Int((Double(seconds) / 60).rounded(.up))) min left") }
        return localized("\(seconds / 3600) h \((seconds % 3600) / 60) min left")
    }

    /// "3:06", "1:02:03".
    static func duration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }

    static func filesDownloaded(_ count: Int) -> String {
        count == 1 ? localized("1 file downloaded") : localized("\(count) files downloaded")
    }

    static func percent(_ fraction: Double) -> String {
        fraction.formatted(.percent.precision(.fractionLength(0)))
    }
}

extension DownloadJob {
    var isMusic: Bool { request.format.mode == .music }

    var retryTitle: String { state == .done ? localized("Retry Failed Items") : localized("Retry") }

    /// One line under the title: what is happening right now (SPEC §14 queue rows).
    var statusLine: String {
        switch state {
        case .queued:
            if let resumeAt, resumeAt > Date() {
                let when = resumeAt.formatted(.relative(presentation: .named))
                return diagnosis?.kind == .rateLimited ? localized("Rate-limited by YouTube · continues \(when) at Gentle pace") : localized("Trying again \(when)")
            }
            return localized("Waiting")
        case .downloading:
            var parts: [String] = []
            if let total = targetCount, total > 1, let number = currentNumber {
                parts.append(localized("Downloading \(number) of \(total)"))
            } else if let fraction {
                parts.append(localized("Downloading · \(Format.percent(fraction))"))
            } else {
                parts.append(activity ?? localized("Downloading"))
            }
            if targetCount == nil, request.isListOfLists, !finished.isEmpty { parts.append(localized("\(finished.count) done")) }
            if let speed, speed > 0 { parts.append(Format.speed(speed)) }
            if let eta, eta > 0 { parts.append(Format.timeLeft(eta)) }
            return parts.joined(separator: " · ")
        case .processing:
            let step = (activity ?? localized("Processing")) + "…"
            if let total = targetCount, total > 1, let number = currentNumber { return localized("\(number) of \(total) · \(step)") }
            return step
        case .paused:
            if let total = targetCount, total > 1 { return localized("Paused · \(settledCount) of \(total)") }
            return localized("Paused")
        case .done:
            if finished.count == 1, (targetCount ?? 1) <= 1, failures.isEmpty {
                return finished[0].playable == false ? localized("QuickTime can't play this file") : finished[0].badge ?? localized("Done")
            }
            var parts = [Format.filesDownloaded(finished.count)]
            if alreadyInArchive > 0 { parts.append(localized("\(alreadyInArchive) already there")) }
            if skipped > 0 { parts.append(localized("\(skipped) skipped")) }
            if !failures.isEmpty { parts.append(localized("\(failures.count) failed")) }
            return parts.joined(separator: " · ")
        case .failed:
            let reason = diagnosis.map { "\($0.title): \($0.message)" } ?? localized("Failed")
            return finished.isEmpty ? reason : "\(reason) · \(Format.filesDownloaded(finished.count))"
        case .cancelled:
            return finished.isEmpty ? localized("Cancelled") : localized("Cancelled") + " · " + Format.filesDownloaded(finished.count)
        }
    }
}

extension OutputFormat {
    /// "Download as M4A".
    var shortName: String {
        switch self {
        case .m4a: "M4A"
        case .originalAudio: localized("Original Audio")
        case .mp3: "MP3"
        case .lossless: "ALAC"
        case .mp4: "MP4"
        case .originalVideo: localized("Original Video")
        }
    }
}

extension Pace {
    /// Labels for the pace pickers (Settings ▸ Network and the Options sheet).
    var displayName: String {
        switch self {
        case .automatic: localized("Automatic (Balanced above 50 items)")
        case .fast: localized("Fast")
        case .balanced: localized("Balanced")
        case .gentle: localized("Gentle (fewer bot checks)")
        }
    }
}
