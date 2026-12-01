import Foundation

/// What went wrong, in the order the interpreter prefers them: root causes
/// (disk, tools, bot checks) beat the symptoms they produce (missing formats, 403s).
public enum ErrorKind: String, Sendable, CaseIterable, Codable {
    case diskFull
    case toolMissing
    case permissionDenied
    case nameTooLong
    case jsRuntimeMissing
    case botCheck
    case rateLimited
    case membersOnly
    case ageRestricted
    case notYetReleased
    case unavailable
    case network
    case notFound
    case unsupportedURL
    case missingChannelTab
    case formatUnavailable
    case outdated
    case other

    public var title: String {
        switch self {
        case .diskFull: localized("Disk full")
        case .toolMissing: localized("Processing tool missing")
        case .permissionDenied: localized("Can't save here")
        case .nameTooLong: localized("File name too long")
        case .jsRuntimeMissing: localized("YouTube helper missing")
        case .botCheck: localized("YouTube bot check")
        case .rateLimited: localized("Rate-limited")
        case .membersOnly: localized("Members-only")
        case .ageRestricted: localized("Age-restricted")
        case .notYetReleased: localized("Not released yet")
        case .unavailable: localized("Unavailable")
        case .network: localized("No connection")
        case .notFound: localized("Not found")
        case .unsupportedURL: localized("Site not supported")
        case .missingChannelTab: localized("No Videos tab")
        case .formatUnavailable: localized("Quality not offered")
        case .outdated: localized("yt-dlp needs an update")
        case .other: localized("Download failed")
        }
    }

    /// One-sentence cause (SPEC §13). `.other` shows the error line itself instead.
    public var message: String {
        switch self {
        case .diskFull: localized("The disk is full.")
        case .toolMissing: localized("A processing tool is missing.")
        case .permissionDenied: localized("Can't write to that folder.")
        case .nameTooLong: localized("The file name would be too long for this disk.")
        case .jsRuntimeMissing: localized("The YouTube helper (Deno) is missing or broken.")
        case .botCheck: localized("YouTube wants proof you're human (too many requests from this network).")
        case .rateLimited: localized("YouTube is rate-limiting you.")
        case .membersOnly: localized("Members-only video.")
        case .ageRestricted: localized("Age-restricted.")
        case .notYetReleased: localized("Not released yet.")
        case .unavailable: localized("It is private, was deleted or isn't available here.")
        case .network: localized("Can't reach the site. Check your internet connection.")
        case .notFound: localized("Nothing was found at this link. It may be mistyped, private or deleted.")
        case .unsupportedURL: localized("yt-dlp doesn't support this site.")
        case .missingChannelTab: localized("This channel has no Videos tab. Automatic “Topic” channels only list albums.")
        case .formatUnavailable: localized("That quality isn't offered for this item.")
        case .outdated: localized("yt-dlp is probably outdated.")
        case .other: localized("The download failed.")
        }
    }

    public var action: ErrorAction {
        switch self {
        case .diskFull: .openStorageSettings
        case .toolMissing: .reinstallTools
        case .permissionDenied: .chooseAnotherFolder
        case .nameTooLong: .retry
        case .jsRuntimeMissing: .reinstallDeno
        case .botCheck: .retryLaterGentleOrCookies
        case .rateLimited: .pauseAndSwitchToGentle
        case .membersOnly: .useMemberCookies
        case .ageRestricted: .useBrowserCookies
        case .notYetReleased: .retryLater
        case .unavailable: .skip
        case .network: .retry
        case .notFound: .none
        case .unsupportedURL: .none
        case .missingChannelTab: .useReleasesTab
        case .formatUnavailable: .retryRelaxedFormat
        case .outdated: .updateYtDlp
        case .other: .copyLog
        }
    }

    /// Counted as "skipped", not "failed", in playlist and channel jobs.
    public var countsAsSkipped: Bool { self == .unavailable || self == .notYetReleased }

    /// Not about one item: whatever comes next would fail the same way.
    public var stopsEverything: Bool {
        [.diskFull, .toolMissing, .permissionDenied, .jsRuntimeMissing, .botCheck, .rateLimited, .network, .outdated].contains(self)
    }

    /// Kinds also looked for in WARNING lines: they often explain a symptom (missing
    /// format, 403). yt-dlp prints e.g. "Signature solving failed" and "YouTube said:
    /// ERROR - Precondition check failed" as warnings.
    var countsInWarnings: Bool { [.toolMissing, .jsRuntimeMissing, .botCheck, .rateLimited, .outdated].contains(self) }

    /// Warnings strong enough to also explain an error the table doesn't know. A rate
    /// limit on subtitles, say, is not: the real failure is then shown verbatim.
    var isStrongWarning: Bool { [.toolMissing, .jsRuntimeMissing, .outdated].contains(self) }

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
    case useReleasesTab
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
        case .retryLaterGentleOrCookies: localized("Retry Gently")
        case .pauseAndSwitchToGentle: localized("Pause 30 min, Then Go Gentle")
        case .reinstallDeno: localized("Reinstall Deno")
        case .updateYtDlp: localized("Update yt-dlp")
        case .retryRelaxedFormat: localized("Retry with Best Available")
        case .useReleasesTab: localized("Use the Releases Tab")
        case .skip: nil
        case .useMemberCookies: localized("Use Browser Cookies…")
        case .useBrowserCookies: localized("Use Browser Cookies…")
        case .retryLater: localized("Retry Later")
        case .reinstallTools: localized("Reinstall Tools")
        case .openStorageSettings: localized("Open Storage Settings")
        case .chooseAnotherFolder: localized("Choose Another Folder…")
        case .retry: localized("Retry")
        case .copyLog: localized("Copy Log")
        case .none: nil
        }
    }

    /// Longer hint under the button where the table gives one.
    public var hint: String? {
        switch self {
        case .retryLaterGentleOrCookies: localized("Retry later with Gentle pace, or turn on browser cookies.")
        case .pauseAndSwitchToGentle: localized("The job pauses for 30 minutes and continues at Gentle pace.")
        case .retryRelaxedFormat: localized("Retries once with the best format the site offers.")
        case .useReleasesTab: localized("Downloads the artist's albums and singles instead, one folder per release.")
        case .useMemberCookies: localized("Needs cookies from an account with a membership.")
        case .retryLater: localized("Subscriptions try again later automatically.")
        default: nil
        }
    }
}

/// A friendly reading of yt-dlp's stderr.
public struct Diagnosis: Sendable, Equatable, Codable {
    public var kind: ErrorKind
    /// The line that matched, verbatim.
    public var line: String
    /// From "ERROR: [youtube] <id>: …" when present.
    public var extractor: String?
    public var itemID: String?

    public var title: String { missingTab.map { localized("No \($0) tab") } ?? kind.title }
    public var action: ErrorAction { missingTab == nil ? kind.action : .none }
    public var countsAsSkipped: Bool { kind.countsAsSkipped }

    /// One of Cratedigger's own messages.
    static func own(_ message: String, kind: ErrorKind = .other) -> Diagnosis { Diagnosis(kind: kind, line: "ERROR: " + message) }

    /// One sentence for the user. Unknown errors show yt-dlp's own words.
    public var message: String {
        if let missingTab { return localized("This channel has no \(missingTab) tab. Pick another one.") }
        return kind == .other ? LogLine(line).message : kind.message
    }

    /// The channel tab that doesn't exist, unless it is Videos (which has its own advice).
    private var missingTab: String? {
        guard kind == .missingChannelTab, let match = line.firstMatch(of: /does not have an? (\w+) tab/) else { return nil }
        let tab = match.1.lowercased()
        return tab == "videos" ? nil : ChannelTab(rawValue: tab)?.displayName ?? tab.capitalized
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
        Rule(kind: .nameTooLong, patterns: [#"File name too long"#, #"\[Errno 63\]"#]),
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
            #"This video is not available"#, #"This video is no longer available"#, #"This video is unavailable"#,
        ]),
        Rule(kind: .network, patterns: [
            #"nodename nor servname"#, #"Network is unreachable"#, #"No route to host"#, #"timed out"#,
            #"Connection refused"#, #"Connection reset by peer"#, #"Temporary failure in name resolution"#,
            #"Internet connection appears to be offline"#,
        ]),
        Rule(kind: .notFound, patterns: [
            #"HTTP Error 404"#, #"Requested entity was not found"#, #"The playlist does not exist"#, #"This channel does not exist"#,
        ]),
        Rule(kind: .unsupportedURL, patterns: [#"Unsupported URL"#]),
        Rule(kind: .missingChannelTab, patterns: [#"This channel does not have an? \w+ tab"#]),
        Rule(kind: .formatUnavailable, patterns: [#"Requested format is not available"#]),
        Rule(kind: .outdated, patterns: [#"HTTP Error 403"#, #"Unable to extract"#, #"Precondition check failed"#]),
    ]

    private static let compiled: [(ErrorKind, [NSRegularExpression])] = rules.map { rule in
        (rule.kind, rule.patterns.compactMap { try? NSRegularExpression(pattern: $0, options: [.caseInsensitive]) })
    }

    private static let itemPattern = try? NSRegularExpression(pattern: #"^(?:ERROR|WARNING): \[([^\]]+)\] ([^\s:]+): "#)

    /// The JavaScript runtime ran, but yt-dlp's challenge solver failed inside it (seen
    /// 2026-11-29: "[jsc] Error solving 2 challenge requests using "deno" provider: Error
    /// running deno process"). YouTube changed its player: a newer yt-dlp is the fix.
    private static let solverCrash = try? NSRegularExpression(
        pattern: #"\[jsc\] Error solving|Error running \w+ process"#, options: [.caseInsensitive])

    /// Reads one ERROR line on its own (an item's failure reason while a playlist
    /// runs). Returns nil for warnings and other log lines.
    public static func diagnose(line: String) -> Diagnosis? {
        let text = line.trimmingCharacters(in: .whitespacesAndNewlines)
        guard LogLine(text).level == .error else { return nil }
        return diagnosis(kind(of: text) ?? .other, line: text)
    }

    /// Reads a failed job's output and picks the most useful explanation:
    /// 1. Errors that only mean "skipped" (private, premiere) step aside when another
    ///    error explains the failure.
    /// 2. The highest-priority known error wins; if it is only a symptom (missing format,
    ///    403), a cause found in a WARNING line wins instead.
    /// 3. An error the table doesn't know is shown verbatim, unless a strong warning
    ///    (JS runtime, tools, outdated yt-dlp) explains it.
    /// 4. "Challenge solving failed" after the solver crashed in a working runtime means
    ///    yt-dlp is outdated, not that the runtime is missing.
    public static func diagnose(lines: some Sequence<String>) -> Diagnosis? {
        var errors: [(line: String, kind: ErrorKind?)] = []
        var bestWarning: (rank: Int, line: String, kind: ErrorKind)?
        var crashedSolver: String?

        for raw in lines {
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            switch LogLine(line).level {
            case .error:
                errors.append((line, kind(of: line)))
            case .warning:
                // "returncode: -9": macOS killed Deno itself, so Deno is the problem.
                if crashedSolver == nil, !line.contains("returncode: -"),
                   solverCrash?.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)) != nil {
                    crashedSolver = line
                }
                guard let kind = kind(of: line), kind.countsInWarnings, let rank = rank(of: kind) else { continue }
                if bestWarning == nil || rank < bestWarning!.rank { bestWarning = (rank, line, kind) }
            case .info:
                continue
            }
        }
        if let crashedSolver, bestWarning?.kind == .jsRuntimeMissing, let rank = rank(of: .outdated) {
            bestWarning = (rank, crashedSolver, .outdated)
        }

        let failures = errors.filter { !($0.kind?.countsAsSkipped ?? false) }
        let pool = failures.isEmpty ? errors : failures
        var bestError: (rank: Int, line: String, kind: ErrorKind)?
        for error in pool {
            guard let kind = error.kind, let rank = rank(of: kind) else { continue }
            if bestError == nil || rank <= bestError!.rank { bestError = (rank, error.line, kind) }
        }

        if let bestError {
            if bestError.kind.isSymptom, let bestWarning { return diagnosis(bestWarning.kind, line: bestWarning.line) }
            return diagnosis(bestError.kind, line: bestError.line)
        }
        if let unknown = pool.last {
            if let bestWarning, bestWarning.kind.isStrongWarning { return diagnosis(bestWarning.kind, line: bestWarning.line) }
            return diagnosis(.other, line: unknown.line)
        }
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
        var result = Diagnosis(kind: kind, line: ArgumentBuilder.redactedLine(line))
        let range = NSRange(line.startIndex..., in: line)
        if let match = itemPattern?.firstMatch(in: line, range: range),
           let extractor = Range(match.range(at: 1), in: line), let id = Range(match.range(at: 2), in: line) {
            result.extractor = String(line[extractor])
            result.itemID = String(line[id])
        }
        return result
    }
}
