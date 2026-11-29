import Foundation
import Testing
@testable import CratediggerKit

/// Test fixtures, read from the source tree (so record modes can write them back).
enum Fixtures {
    static let folder = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "Fixtures")

    static func text(_ name: String) throws -> String {
        try String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }

    static func lines(_ name: String) throws -> [String] {
        LineProtocolParser.lines(in: try text(name))
    }

    /// `stderr-samples.txt`: "<kind> <origin> <line>" rows.
    static func stderrSamples() throws -> [(kind: String, origin: String, line: String)] {
        try lines("stderr-samples.txt").filter { !$0.hasPrefix("#") }.map { row in
            let parts = row.split(separator: " ", maxSplits: 2).map(String.init)
            return (parts[0], parts[1], parts[2])
        }
    }
}

@Suite("LineProtocolParser")
struct LineProtocolParserTests {
    @Test func specExampleLinesDecode() throws {
        let item = LineProtocolParser.parse(#"YTDLP_ITEM {"id": "sample", "title": "sample"}"#)
        #expect(item == .item(ItemStart(id: "sample", title: "sample")))

        guard case let .progress(progress) = LineProtocolParser.parse(
            #"YTDLP_PROGRESS {"status": "downloading", "downloaded_bytes": 523264, "total_bytes": 1500000, "speed": 613924.779, "eta": 1}"#
        ) else { Issue.record("not progress"); return }
        #expect(progress.status == .downloading)
        #expect(progress.downloadedBytes == 523_264)
        #expect(progress.expectedBytes == 1_500_000)
        #expect(progress.speed == 613_924.779)
        #expect(progress.eta == 1)
        #expect(abs((progress.fraction ?? 0) - 0.348842) < 0.0001)

        guard case let .progress(finished) = LineProtocolParser.parse(
            #"YTDLP_PROGRESS {"status": "finished", "downloaded_bytes": 1500000, "total_bytes": 1500000, "speed": 612960.08}"#
        ) else { Issue.record("not progress"); return }
        #expect(finished.status == .finished)
        #expect(finished.fraction == 1)

        #expect(LineProtocolParser.parse(#"YTDLP_PP {"status": "started", "postprocessor": "ExtractAudio"}"#)
            == .postprocess(PostprocessStep(status: .started, postprocessor: "ExtractAudio")))

        let done = LineProtocolParser.parse(
            #"YTDLP_DONE {"id": "abc123XYZ00", "title": "Noche de Luna (1974)", "filepath": "/Users/me/Music/Cratedigger/Discos Viajantes/126 - Grupo Raro - Noche de Luna (1974).m4a", "ext": "m4a", "acodec": "mp4a.40.2", "format_id": "140"}"#
        )
        #expect(done == .done(ItemDone(id: "abc123XYZ00", title: "Noche de Luna (1974)",
                                       filepath: "/Users/me/Music/Cratedigger/Discos Viajantes/126 - Grupo Raro - Noche de Luna (1974).m4a",
                                       ext: "m4a", acodec: "mp4a.40.2", formatID: "140")))
    }

    /// Real output of a local run (stdout and stderr captured separately).
    @Test func realLocalRunParsesEveryLine() throws {
        let stdout = try Fixtures.lines("Logs/local-m4a.stdout.log").map(LineProtocolParser.parse)
        let stderr = try Fixtures.lines("Logs/local-m4a.stderr.log").map(LineProtocolParser.parse)
        let progress = stdout.compactMap { if case let .progress(p) = $0 { p } else { nil } }
        #expect(stdout.filter { if case .item = $0 { true } else { false } }.count == 1)
        #expect(stdout.filter { if case .done = $0 { true } else { false } }.count == 1)
        #expect(progress.count == 7)
        #expect(progress.map { $0.fraction ?? -1 } == progress.map { $0.fraction ?? -1 }.sorted())
        #expect(progress.last?.status == .finished)
        let steps = stderr.compactMap { if case let .postprocess(step) = $0 { step } else { nil } }
        #expect(steps.map(\.postprocessor) == ["ExtractAudio", "ExtractAudio", "MoveFiles", "MoveFiles"])
        #expect(!(stdout + stderr).contains { if case .log = $0 { true } else { false } })
    }

    /// Real run of the full M4A recipe (local file, cdctl as cover hook): the
    /// post-processing order, the parsed title and the quality badge.
    @Test func realRunWithCoverHookAndTags() throws {
        let events = try (Fixtures.lines("Logs/local-hook-m4a.stdout.log") + Fixtures.lines("Logs/local-hook-m4a.stderr.log"))
            .map(LineProtocolParser.parse)
        let started = events.compactMap { if case let .postprocess(step) = $0, step.status == .started { step.postprocessor } else { nil } }
        #expect(started == ["MetadataParser", "ThumbnailsConvertor", "Exec", "ExtractAudio", "Metadata", "EmbedThumbnail", "MoveFiles"])
        let done = try #require(events.compactMap { if case let .done(done) = $0 { done } else { nil } }.first)
        #expect(done.title == "Noche de Luna (1974)")
        #expect(done.filepath == "/Users/me/Music/Cratedigger/Grupo Raro - Noche de Luna (1974).m4a")
        #expect(done.quality(for: .m4a).badge == "No re-encode · AAC 128 kbps")
        #expect(!events.contains { if case .log = $0 { true } else { false } })
    }

    @Test func missingSizesFallBackToEstimateThenFragments() throws {
        func progress(_ json: String) throws -> DownloadProgress {
            guard case let .progress(p) = LineProtocolParser.parse("YTDLP_PROGRESS " + json) else { throw CocoaError(.coderReadCorrupt) }
            return p
        }
        let estimated = try progress(#"{"status": "downloading", "downloaded_bytes": 250, "total_bytes_estimate": 1000.4}"#)
        #expect(estimated.totalBytes == nil)
        #expect(estimated.expectedBytes == 1000)
        #expect(estimated.fraction == 0.25)
        let fragments = try progress(#"{"status": "downloading", "downloaded_bytes": 5000, "fragment_index": 3, "fragment_count": 12}"#)
        #expect(fragments.fraction == 0.25)
        let unknown = try progress(#"{"status": "downloading", "downloaded_bytes": 5000}"#)
        #expect(unknown.fraction == nil)
    }

    @Test func numbersMayBeFloatsStringsNullOrNaN() throws {
        guard case let .item(item) = LineProtocolParser.parse(
            #"YTDLP_ITEM {"id": "x", "playlist_index": "7", "n_entries": 214.0, "duration": 213.4, "channel": null}"#
        ) else { Issue.record("not an item"); return }
        #expect(item.playlistIndex == 7)
        #expect(item.entryCount == 214)
        #expect(item.duration == 213.4)
        #expect(item.channel == nil)

        guard case let .progress(progress) = LineProtocolParser.parse(
            #"YTDLP_PROGRESS {"status": "downloading", "downloaded_bytes": 10, "speed": NaN, "eta": Infinity}"#
        ) else { Issue.record("NaN/Infinity should not break decoding"); return }
        #expect(progress.speed == nil)
        #expect(progress.eta == nil)
    }

    @Test func malformedAndOtherLinesBecomeLogLines() {
        #expect(LineProtocolParser.parse("YTDLP_PROGRESS {not json") == .log(LogLine("YTDLP_PROGRESS {not json")))
        guard case let .log(error) = LineProtocolParser.parse("ERROR: Unsupported URL: https://example.com/") else {
            Issue.record("not a log line"); return
        }
        #expect(error.level == .error)
        #expect(error.message == "Unsupported URL: https://example.com/")
        guard case let .log(warning) = LineProtocolParser.parse("WARNING: [generic] Falling back on generic information extractor\r") else {
            Issue.record("not a log line"); return
        }
        #expect(warning.level == .warning)
        #expect(warning.text == "WARNING: [generic] Falling back on generic information extractor")
        #expect(LineProtocolParser.parse("[download] 100% of 1.2MiB") == .log(LogLine("[download] 100% of 1.2MiB")))
        #expect(LineProtocolParser.parse("") == .log(LogLine("")))
    }

    @Test func unicodeTitlesAndEscapesSurvive() {
        let line = #"YTDLP_DONE {"id": "a", "title": "Café — 日本の歌 \"live\"", "filepath": "/M/01 - Café.m4a", "ext": "m4a"}"#
        guard case let .done(done) = LineProtocolParser.parse(line) else { Issue.record("not done"); return }
        #expect(done.title == "Café — 日本の歌 \"live\"")
        #expect(done.filepath == "/M/01 - Café.m4a")
    }

    @Test func splitsChunksOnAnyLineEnding() {
        #expect(LineProtocolParser.lines(in: "a\r\nb\rc\n\nd") == ["a", "b", "c", "d"])
    }

    @Test func postprocessorsHavePlainActivities() {
        func activity(_ key: String) -> String { PostprocessStep(status: .started, postprocessor: key).activity }
        #expect(activity("ExtractAudio") == "Extracting audio")
        #expect(activity("EmbedThumbnail") == "Embedding cover")
        #expect(activity("Merger") == "Merging video and audio")
        #expect(activity("FixupM4a") == "Fixing up file")
        #expect(activity("SomethingNew") == "SomethingNew")
    }
}

@Suite("QualityVerdict")
struct QualityVerdictTests {
    @Test func remuxedAACIsNoReencode() {
        let done = ItemDone(ext: "m4a", acodec: "mp4a.40.2", vcodec: "none", formatID: "140", abr: 129.477)
        #expect(done.quality(for: .m4a) == .noReencode(codec: "AAC", kbps: 129))
        #expect(done.quality(for: .m4a).badge == "No re-encode · AAC 129 kbps")
    }

    @Test func opusIntoM4AIsConverted() {
        let verdict = ItemDone(ext: "m4a", acodec: "opus", formatID: "251").quality(for: .m4a)
        #expect(verdict == .converted(from: "Opus", to: "AAC"))
        #expect(verdict.badge == "Converted · Opus → AAC")
        #expect(verdict.isReencode)
    }

    @Test func keptStreamsAndMP3Conversions() {
        #expect(ItemDone(ext: "mp3", acodec: "mp3").quality(for: .m4a) == .noReencode(codec: "MP3", kbps: nil))
        #expect(ItemDone(ext: "opus", acodec: "opus", abr: 135.2).quality(for: .originalAudio) == .noReencode(codec: "Opus", kbps: 135))
        #expect(ItemDone(ext: "mp3", acodec: "opus").quality(for: .mp3) == .converted(from: "Opus", to: "MP3"))
        #expect(ItemDone(ext: "m4a", acodec: "mp4a.6b").quality(for: .m4a) == .converted(from: "MP3", to: "AAC"))
    }

    @Test func losslessVideoAndUnknown() {
        #expect(ItemDone(ext: "m4a", acodec: "opus").quality(for: .lossless) == .lossless(codec: "ALAC"))
        #expect(ItemDone(ext: "m4a", acodec: "opus").quality(for: .lossless).badge == "No further loss · ALAC")
        #expect(ItemDone(ext: "flac", acodec: "flac").quality(for: .lossless) == .lossless(codec: "FLAC"))
        #expect(ItemDone(ext: "mp4", acodec: "mp4a.40.2", vcodec: "avc1.640028").quality(for: .mp4) == .noReencode(codec: "H.264", kbps: nil))
        #expect(ItemDone(ext: "mkv", acodec: "opus", vcodec: "vp09.00.40.08").quality(for: .originalVideo).badge == "No re-encode · VP9")
        // The local file run reports no acodec at all.
        let local = ItemDone(id: "sample", ext: "m4a", vcodec: "none", formatID: "mp4a-latm")
        #expect(local.quality(for: .m4a) == .unknown)
        #expect(local.quality(for: .m4a).badge == nil)
    }
}

@Suite("ErrorInterpreter")
struct ErrorInterpreterTests {
    static let samples: [(kind: String, origin: String, line: String)] = (try? Fixtures.stderrSamples()) ?? []

    @Test func everyTableRowHasSamples() throws {
        let kinds = Set(Self.samples.map(\.kind))
        #expect(Self.samples.count >= 30)
        for kind in ErrorKind.allCases {
            #expect(kinds.contains(kind.rawValue), "no stderr sample for \(kind)")
        }
    }

    @Test(arguments: samples.map(\.line))
    func sampleLineIsRecognised(line: String) throws {
        let expected = try #require(Self.samples.first { $0.line == line }.flatMap { ErrorKind(rawValue: $0.kind) })
        if LogLine(line).level == .error {
            #expect(ErrorInterpreter.diagnose(line: line)?.kind == expected)
        } else {
            #expect(ErrorInterpreter.diagnose(line: line) == nil)
            #expect(ErrorInterpreter.kind(of: line) == expected)
            #expect(expected.countsInWarnings)
        }
        // A sample on its own (as the only output of a failed job) gives the same answer.
        #expect(ErrorInterpreter.diagnose(lines: [line])?.kind == expected)
    }

    @Test func messagesAndActionsFollowTheTable() throws {
        let bot = try #require(ErrorInterpreter.diagnose(line: Self.samples[0].line))
        #expect(bot.title == "YouTube bot check")
        #expect(bot.message == "YouTube wants proof you're human (too many requests from this network).")
        #expect(bot.action == .retryLaterGentleOrCookies)
        #expect(bot.action.hint == "Retry later with Gentle pace, or turn on browser cookies.")
        #expect(bot.extractor == "youtube")
        #expect(bot.itemID == "BHcfpV8vUZU")

        let limited = try #require(ErrorInterpreter.diagnose(line: "ERROR: [youtube] x: HTTP Error 429: Too Many Requests"))
        #expect(limited.pauseMinutes == 30)
        #expect(limited.action == .pauseAndSwitchToGentle)
        #expect(ErrorKind.unavailable.countsAsSkipped && ErrorKind.notYetReleased.countsAsSkipped)
        #expect(!ErrorKind.membersOnly.countsAsSkipped)
        #expect(ErrorKind.unsupportedURL.action.buttonTitle == nil)
        #expect(ErrorKind.outdated.action == .updateYtDlp)
        #expect(ErrorKind.formatUnavailable.action == .retryRelaxedFormat)
        #expect(ErrorKind.jsRuntimeMissing.action == .reinstallDeno)
        #expect(ErrorKind.diskFull.action == .openStorageSettings)
        #expect(ErrorKind.permissionDenied.action == .chooseAnotherFolder)
        #expect(ErrorKind.toolMissing.action == .reinstallTools)
    }

    @Test func unknownErrorIsShownVerbatim() throws {
        let lines = ["[info] something", "ERROR: [youtube:tab] @x: first problem", "ERROR: [youtube:tab] @x: Unable to recognize tab page"]
        let diagnosis = try #require(ErrorInterpreter.diagnose(lines: lines))
        #expect(diagnosis.kind == .other)
        #expect(diagnosis.message == "[youtube:tab] @x: Unable to recognize tab page")
        #expect(diagnosis.itemID == "@x")
        #expect(diagnosis.action == .copyLog)
    }

    @Test func rootCauseInWarningBeatsSymptom() throws {
        let lines = [
            "WARNING: [youtube] BHcfpV8vUZU: Signature solving failed: Some formats may be missing.",
            "ERROR: [youtube] BHcfpV8vUZU: Requested format is not available. Use --list-formats for a list of available formats",
        ]
        #expect(ErrorInterpreter.diagnose(lines: lines)?.kind == .jsRuntimeMissing)
        let precondition = [
            "WARNING: [youtube] YouTube said: ERROR - Precondition check failed.",
            "ERROR: [youtube] BHcfpV8vUZU: Unable to download API page: HTTP Error 400: Bad Request",
        ]
        #expect(ErrorInterpreter.diagnose(lines: precondition)?.kind == .outdated)
    }

    /// Real output from 2026-11-29 (yt-dlp 2026.10.26, Deno 2.9.8): Deno ran, the solver
    /// crashed on YouTube's new player and the M4A stream answered 403.
    @Test func crashingChallengeSolverMeansUpdateYtDlpNotReinstallDeno() throws {
        let lines = [
            #"WARNING: [youtube] [jsc] Error solving 2 challenge requests using "deno" provider: Error running deno process (returncode: 1): error: Uncaught (in promise) TypeError: a.addOnDisposeCallback is not a function"#,
            "    at Object.g.X (eval at <anonymous> (file:///tmp/$deno$stdin.js:58:6268), <anonymous>:4345:7)",
            "WARNING: [youtube] BHcfpV8vUZU: Signature solving failed: Some formats may be missing. Ensure you have a supported JavaScript runtime and challenge solver script distribution installed.",
            "WARNING: [youtube] BHcfpV8vUZU: n challenge solving failed: Some formats may be missing. Ensure you have a supported JavaScript runtime and challenge solver script distribution installed.",
            "ERROR: unable to download video data: HTTP Error 403: Forbidden",
        ]
        let diagnosis = try #require(ErrorInterpreter.diagnose(lines: lines))
        #expect(diagnosis.kind == .outdated)
        #expect(diagnosis.action == .updateYtDlp)
        #expect(diagnosis.itemID == nil) // "[jsc]" is not an item
        // Without the crash it really is the runtime: no Deno, no solver.
        #expect(ErrorInterpreter.diagnose(lines: lines.dropFirst(2))?.kind == .jsRuntimeMissing)
        // A crash with nothing failing gives no message at all (other formats may have worked).
        #expect(ErrorInterpreter.diagnose(lines: lines.prefix(1)) == nil)
    }

    @Test func realErrorBeatsUnrelatedWarning() {
        let lines = [
            "WARNING: [youtube] BHcfpV8vUZU: n challenge solving failed: Some formats may be missing.",
            "ERROR: [youtube] BHcfpV8vUZU: Private video. Sign in if you've been granted access to this video.",
        ]
        #expect(ErrorInterpreter.diagnose(lines: lines)?.kind == .unavailable)
        // Priority across errors: a full disk explains everything after it.
        let disk = ["ERROR: [youtube] a: Video unavailable", "ERROR: unable to write data: [Errno 28] No space left on device"]
        #expect(ErrorInterpreter.diagnose(lines: disk)?.kind == .diskFull)
    }

    @Test func noErrorMeansNoDiagnosis() {
        #expect(ErrorInterpreter.diagnose(lines: ["[download] 100%", "WARNING: [generic] Falling back on generic information extractor"]) == nil)
        #expect(ErrorInterpreter.diagnose(lines: [String]()) == nil)
        #expect(ErrorInterpreter.diagnose(line: "WARNING: [youtube] x: Signature solving failed") == nil)
        #expect(ErrorInterpreter.diagnose(line: "[download] Destination: x.m4a") == nil)
    }

    @Test func realLogsFromLocalRuns() throws {
        let ffmpeg = try #require(ErrorInterpreter.diagnose(lines: try Fixtures.lines("Logs/ffmpeg-missing.stderr.log")))
        #expect(ffmpeg.kind == .toolMissing)
        #expect(ffmpeg.line.hasPrefix("ERROR: Postprocessing: ffprobe and ffmpeg not found"))
        let unsupported = try #require(ErrorInterpreter.diagnose(lines: try Fixtures.lines("Logs/unsupported-url.stderr.log")))
        #expect(unsupported.kind == .unsupportedURL)
        #expect(unsupported.itemID == nil)
    }
}

@Suite("JobLog")
struct JobLogTests {
    @Test func keepsOnlyTheLastLines() {
        var log = JobLog(capacity: 500)
        log.append(contentsOf: (1...503).map { "line \($0)" })
        #expect(log.count == 500)
        #expect(log.droppedCount == 3)
        #expect(log.lines.first == "line 4")
        #expect(log.lines.last == "line 503")
        #expect(log.lines == (4...503).map { "line \($0)" })
    }

    @Test func copyTextMentionsDroppedLines() {
        var log = JobLog(capacity: 2)
        log.append("a")
        #expect(log.text == "a")
        log.append(contentsOf: ["b", "c"])
        #expect(log.text == "[1 earlier line not kept]\nb\nc")
        log.append("d")
        #expect(log.text == "[2 earlier lines not kept]\nc\nd")
        #expect(JobLog(capacity: 0).capacity == 1)
        #expect(JobLog().capacity == 500)
    }
}
