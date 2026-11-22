import Foundation

/// What went wrong, in the order the interpreter prefers them: root causes
/// (disk, tools, bot checks) beat the symptoms they produce (missing formats, 403s).
public enum ErrorKind: String, Sendable, CaseIterable, Codable {
    case diskFull
    case toolMissing
    case permissionDenied
    case jsRuntimeMissing
    case botCheck
    case rateLimited
    case membersOnly
    case ageRestricted
    case notYetReleased
    case unavailable
    case network
    case unsupportedURL
    case formatUnavailable
    case outdated
    case other

    public var title: String {
        switch self {
        case .diskFull: "Disk full"
        case .toolMissing: "Processing tool missing"
        case .permissionDenied: "Can't save here"
        case .jsRuntimeMissing: "YouTube helper missing"
        case .botCheck: "YouTube bot check"
        case .rateLimited: "Rate-limited"
        case .membersOnly: "Members-only"
        case .ageRestricted: "Age-restricted"
        case .notYetReleased: "Not released yet"
        case .unavailable: "Unavailable"
        case .network: "No connection"
        case .unsupportedURL: "Site not supported"
        case .formatUnavailable: "Quality not offered"
        case .outdated: "yt-dlp needs an update"
        case .other: "Download failed"
        }
    }

    /// One-sentence cause (SPEC §13). `.other` shows the error line itself instead.
    public var message: String {
        switch self {
        case .diskFull: "The disk is full."
        case .toolMissing: "A processing tool is missing."
        case .permissionDenied: "Can't write to that folder."
        case .jsRuntimeMissing: "The YouTube helper (Deno) is missing or broken."
        case .botCheck: "YouTube wants proof you're human (too many requests from this network)."
        case .rateLimited: "YouTube is rate-limiting you."
        case .membersOnly: "Members-only video."
        case .ageRestricted: "Age-restricted."
        case .notYetReleased: "Not released yet."
        case .unavailable: "Unavailable: skipped."
        case .network: "Can't reach the site. Check your internet connection."
        case .unsupportedURL: "yt-dlp doesn't support this site."
        case .formatUnavailable: "That quality isn't offered for this item."
        case .outdated: "yt-dlp is probably outdated."
        case .other: "The download failed."
        }
    }

    public var action: ErrorAction {
        switch self {
        case .diskFull: .openStorageSettings
        case .toolMissing: .reinstallTools
        case .permissionDenied: .chooseAnotherFolder
        case .jsRuntimeMissing: .reinstallDeno
        case .botCheck: .retryLaterGentleOrCookies
        case .rateLimited: .pauseAndSwitchToGentle
        case .membersOnly: .useMemberCookies
        case .ageRestricted: .useBrowserCookies
        case .notYetReleased: .retryLater
        case .unavailable: .skip
        case .network: .retry
        case .unsupportedURL: .none
        case .formatUnavailable: .retryRelaxedFormat
        case .outdated: .updateYtDlp
        case .other: .copyLog
        }
    }

    /// Counted as "skipped", not "failed", in playlist and channel jobs.
    public var countsAsSkipped: Bool { self == .unavailable || self == .notYetReleased }

    /// Kinds also looked for in WARNING lines: they often explain a symptom
    /// (missing format, 403, unknown error). yt-dlp prints e.g. "Signature solving
    /// failed" and "YouTube said: ERROR - Precondition check failed" as warnings.
    var countsInWarnings: Bool { [.toolMissing, .jsRuntimeMissing, .botCheck, .rateLimited, .outdated].contains(self) }

    /// Kinds that are usually a consequence of something else.
    var isSymptom: Bool { [.formatUnavailable, .outdated, .other].contains(self) }
}

/// The button offered next to the message.
public enum ErrorAction: String, Sendable, Codable {
    case retryLaterGentleOrCookies
    case pauseAndSwitchToGentle
    case reinstallDeno
    case updateYtDlp
    case retryRelaxedFormat
    case skip
    case useMemberCookies
    case useBrowserCookies
    case retryLater
    case reinstallTools
    case openStorageSettings
    case chooseAnotherFolder
    case retry
    case copyLog
    case none

    public var buttonTitle: String? {
        switch self {
        case .retryLaterGentleOrCookies: "Retry Gently"
        case .pauseAndSwitchToGentle: "Pause 30 min, Then Go Gentle"
        case .reinstallDeno: "Reinstall Deno"
        case .updateYtDlp: "Update yt-dlp"
        case .retryRelaxedFormat: "Retry with Best Available"
        case .skip: nil
        case .useMemberCookies: "Use Browser Cookies…"
        case .useBrowserCookies: "Use Browser Cookies…"
        case .retryLater: "Retry Later"
        case .reinstallTools: "Reinstall Tools"
        case .openStorageSettings: "Open Storage Settings"
        case .chooseAnotherFolder: "Choose Another Folder…"
        case .retry: "Retry"
        case .copyLog: "Copy Log"
        case .none: nil
        }
    }

    /// Longer hint under the button where the table gives one.
    public var hint: String? {
        switch self {
        case .retryLaterGentleOrCookies: "Retry later with Gentle pace, or turn on browser cookies."
        case .pauseAndSwitchToGentle: "The job pauses for 30 minutes and continues at Gentle pace."
        case .retryRelaxedFormat: "Retries once with the best format the site offers."
        case .useMemberCookies: "Needs cookies from an account with a membership."
        case .retryLater: "Subscriptions try again later automatically."
        default: nil
        }
    }
}

/// A friendly reading of yt-dlp's stderr.
public struct Diagnosis: Sendable, Equatable {
    public var kind: ErrorKind
    /// The line that matched, verbatim.
    public var line: String
    /// From "ERROR: [youtube] <id>: …" when present.
    public var extractor: String?
    public var itemID: String?

    public var title: String { kind.title }
    public var action: ErrorAction { kind.action }
    public var countsAsSkipped: Bool { kind.countsAsSkipped }

    /// One sentence for the user. Unknown errors show yt-dlp's own words.
    public var message: String {
        kind == .other ? LogLine(line).message : kind.message
    }

    /// Rate limits pause the job before retrying (SPEC §13).
    public var pauseMinutes: Int? { kind == .rateLimited ? 30 : nil }
}

/// Maps stderr lines to a friendly title, a one-sentence cause and an action (SPEC §13).
public enum ErrorInterpreter {
    struct Rule: Sendable {
        let kind: ErrorKind
        let patterns: [String]
    }

    /// Ordered by priority (first match wins across all lines). Patterns are
    /// case-insensitive regular expressions; wording checked against yt-dlp 2026.10.26.
    static let rules: [Rule] = [
        Rule(kind: .diskFull, patterns: [#"No space left on device"#, #"\[Errno 28\]"#, #"Disk quota exceeded"#]),
        Rule(kind: .toolMissing, patterns: [
            #"ffmpeg not found"#, #"ffprobe not found"#, #"ffprobe and ffmpeg not found"#,
            #"ffmpeg-location .* does not exist"#,
            #"(?:Permission denied|Operation not permitted|No such file or directory): '[^']*/(?:ffmpeg|ffprobe|deno)'"#,
        ]),
        Rule(kind: .permissionDenied, patterns: [#"Permission denied"#, #"Operation not permitted"#, #"Read-only file system"#]),
        Rule(kind: .jsRuntimeMissing, patterns: [
            #"No supported JavaScript runtime"#, #"challenge solving failed"#, #"Signature solving failed"#,
        ]),
        Rule(kind: .botCheck, patterns: [#"Sign in to confirm you.re not a bot"#, #"captcha challenge"#]),
        Rule(kind: .rateLimited, patterns: [
            #"HTTP Error 429"#, #"Too Many Requests"#,
            #"This content isn.t available, try again later"#, #"rate-limited by YouTube"#,
        ]),
        Rule(kind: .membersOnly, patterns: [#"members-only"#, #"Join this channel"#, #"available to this channel.s members"#]),
        Rule(kind: .ageRestricted, patterns: [#"confirm your age"#, #"age-restricted"#, #"inappropriate for some users"#]),
        Rule(kind: .notYetReleased, patterns: [#"Premieres in"#, #"This live event will begin"#, #"Premiere will begin"#]),
        Rule(kind: .unavailable, patterns: [
            #"Private video"#, #"Video unavailable"#, #"has been removed"#, #"account .*terminated"#,
            #"This video is not available"#, #"This video is no longer available"#,
        ]),
        Rule(kind: .network, patterns: [
            #"nodename nor servname"#, #"Network is unreachable"#, #"No route to host"#, #"timed out"#,
            #"Connection refused"#, #"Connection reset by peer"#, #"Temporary failure in name resolution"#,
            #"Internet connection appears to be offline"#,
        ]),
        Rule(kind: .unsupportedURL, patterns: [#"Unsupported URL"#]),
        Rule(kind: .formatUnavailable, patterns: [#"Requested format is not available"#]),
        Rule(kind: .outdated, patterns: [#"HTTP Error 403"#, #"Unable to extract"#, #"Precondition check failed"#]),
    ]

    private static let compiled: [(ErrorKind, [NSRegularExpression])] = rules.map { rule in
        (rule.kind, rule.patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) })
    }

    private static let itemPattern = try? NSRegularExpression(pattern: #"^(?:ERROR|WARNING): \[([^\]]+)\] ([^\s:]+): "#)

    /// Reads one ERROR line on its own (an item's failure reason while a playlist
    /// runs). Returns nil for warnings and other log lines.
    public static func diagnose(line: String) -> Diagnosis? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LogLine(text).level == .error else { return nil }
        return diagnosis(kind(of: text) ?? .other, line: text)
    }

    /// Reads a failed job's output and picks the most useful explanation:
    /// the highest-priority match among ERROR lines; if that is only a symptom,
    /// a root cause found in a WARNING line wins; otherwise the last ERROR line verbatim.
    public static func diagnose(lines: some Sequence<String>) -> Diagnosis? {
        var bestError: (rank: Int, line: String, kind: ErrorKind)?
        var lastError: String?
        var bestWarning: (rank: Int, line: String, kind: ErrorKind)?

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let level = LogLine(line).level
            guard level != .info else { continue }
            if level == .error { lastError = line }
            guard let kind = kind(of: line), let rank = rank(of: kind) else { continue }
            if level == .error {
                if bestError == nil || rank <= bestError!.rank { bestError = (rank, line, kind) }
            } else if kind.countsInWarnings {
                if bestWarning == nil || rank < bestWarning!.rank { bestWarning = (rank, line, kind) }
            }
        }

        if let bestError, !bestError.kind.isSymptom {
            return diagnosis(bestError.kind, line: bestError.line)
        }
        if let bestWarning, lastError != nil {
            return diagnosis(bestWarning.kind, line: bestWarning.line)
        }
        if let bestError { return diagnosis(bestError.kind, line: bestError.line) }
        if let lastError { return diagnosis(.other, line: lastError) }
        if let bestWarning { return diagnosis(bestWarning.kind, line: bestWarning.line) }
        return nil
    }

    static func kind(of line: String) -> ErrorKind? {
        let range = NSRange(line.startIndex..., in: line)
        for (kind, patterns) in compiled where patterns.contains(where: { $0.firstMatch(in: line, range: range) != nil }) {
            return kind
        }
        return nil
    }

    static func rank(of kind: ErrorKind) -> Int? {
        rules.firstIndex { $0.kind == kind }
    }

    private static func diagnosis(_ kind: ErrorKind, line: String) -> Diagnosis {
        var result = Diagnosis(kind: kind, line: line)
        let range = NSRange(line.startIndex..., in: line)
        if let match = itemPattern?.firstMatch(in: line, range: range),
           let extractor = Range(match.range(at: 1), in: line), let id = Range(match.range(at: 2), in: line) {
            result.extractor = String(line[extractor])
            result.itemID = String(line[id])
        }
        return result
    }
}
