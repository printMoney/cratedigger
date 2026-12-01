import Foundation

/// One decoded line of yt-dlp output (SPEC §11).
///
/// Lines arrive on both pipes: with `--print`, yt-dlp writes `YTDLP_ITEM`,
/// `YTDLP_PROGRESS` and `YTDLP_DONE` to stdout but `YTDLP_PP`, warnings and
/// errors to stderr (verified on 2026.10.26). Feed every line from either pipe
/// through `LineProtocolParser.parse(_:)`.
public enum ProtocolEvent: Sendable, Equatable {
    case item(ItemStart)
    case progress(DownloadProgress)
    case postprocess(PostprocessStep)
    case done(ItemDone)
    case listEnd(ListEnd)
    case log(LogLine)
}

/// `YTDLP_ITEM`: an item is about to download. Missing keys are simply absent.
public struct ItemStart: Sendable, Equatable, Decodable {
    public var id: String?
    public var title: String?
    public var playlistIndex: Int?
    /// `n_entries`: size of the whole playlist/channel (for "n of N").
    public var entryCount: Int?
    public var webpageURL: String?
    /// Seconds.
    public var duration: Double?
    public var channel: String?

    public init(id: String? = nil, title: String? = nil, playlistIndex: Int? = nil, entryCount: Int? = nil,
                webpageURL: String? = nil, duration: Double? = nil, channel: String? = nil) {
        self.id = id
        self.title = title
        self.playlistIndex = playlistIndex
        self.entryCount = entryCount
        self.webpageURL = webpageURL
        self.duration = duration
        self.channel = channel
    }

    enum CodingKeys: String, CodingKey {
        case id, title, duration, channel
        case playlistIndex = "playlist_index"
        case entryCount = "n_entries"
        case webpageURL = "webpage_url"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexibleString(.id)
        title = c.flexibleString(.title)
        playlistIndex = c.flexibleInt(.playlistIndex)
        entryCount = c.flexibleInt(.entryCount)
        webpageURL = c.flexibleString(.webpageURL)
        duration = c.flexibleDouble(.duration)
        channel = c.flexibleString(.channel)
    }
}

/// `YTDLP_PROGRESS`: download progress of the current file.
public struct DownloadProgress: Sendable, Equatable, Decodable {
    public enum Status: String, Sendable, Equatable {
        case downloading, finished, error, other
    }

    public var status: Status
    public var downloadedBytes: Int64?
    public var totalBytes: Int64?
    public var totalBytesEstimate: Int64?
    /// Bytes per second.
    public var speed: Double?
    /// Seconds left.
    public var eta: Int?
    public var fragmentIndex: Int?
    public var fragmentCount: Int?

    public init(status: Status, downloadedBytes: Int64? = nil, totalBytes: Int64? = nil, totalBytesEstimate: Int64? = nil,
                speed: Double? = nil, eta: Int? = nil, fragmentIndex: Int? = nil, fragmentCount: Int? = nil) {
        self.status = status
        self.downloadedBytes = downloadedBytes
        self.totalBytes = totalBytes
        self.totalBytesEstimate = totalBytesEstimate
        self.speed = speed
        self.eta = eta
        self.fragmentIndex = fragmentIndex
        self.fragmentCount = fragmentCount
    }

    enum CodingKeys: String, CodingKey {
        case status, speed, eta
        case downloadedBytes = "downloaded_bytes"
        case totalBytes = "total_bytes"
        case totalBytesEstimate = "total_bytes_estimate"
        case fragmentIndex = "fragment_index"
        case fragmentCount = "fragment_count"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.flexibleString(.status).flatMap(Status.init(rawValue:)) ?? .other
        downloadedBytes = c.flexibleInt64(.downloadedBytes)
        totalBytes = c.flexibleInt64(.totalBytes)
        totalBytesEstimate = c.flexibleInt64(.totalBytesEstimate)
        speed = c.flexibleDouble(.speed)
        eta = c.flexibleInt(.eta)
        fragmentIndex = c.flexibleInt(.fragmentIndex)
        fragmentCount = c.flexibleInt(.fragmentCount)
    }

    /// Best known file size: exact if the site sent it, else yt-dlp's estimate.
    public var expectedBytes: Int64? {
        if let totalBytes, totalBytes > 0 { return totalBytes }
        if let totalBytesEstimate, totalBytesEstimate > 0 { return totalBytesEstimate }
        return nil
    }

    /// 0…1, or nil when unknown (show an indeterminate bar).
    public var fraction: Double? {
        if status == .finished { return 1 }
        if let expected = expectedBytes, let downloaded = downloadedBytes {
            return min(1, max(0, Double(downloaded) / Double(expected)))
        }
        if let index = fragmentIndex, let count = fragmentCount, count > 0 {
            return min(1, max(0, Double(index) / Double(count)))
        }
        return nil
    }
}

/// `YTDLP_PP`: a post-processing step started or finished.
public struct PostprocessStep: Sendable, Equatable, Decodable {
    public enum Status: String, Sendable, Equatable {
        case started, processing, finished, other
    }

    public var status: Status
    /// yt-dlp's key, e.g. "ExtractAudio", "EmbedThumbnail", "MoveFiles".
    public var postprocessor: String

    public init(status: Status, postprocessor: String) {
        self.status = status
        self.postprocessor = postprocessor
    }

    enum CodingKeys: String, CodingKey { case status, postprocessor }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        status = c.flexibleString(.status).flatMap(Status.init(rawValue:)) ?? .other
        postprocessor = c.flexibleString(.postprocessor) ?? ""
    }

    /// Short, plain description for the queue row ("Embedding cover").
    public var activity: String {
        switch postprocessor {
        case "ExtractAudio": "Extracting audio"
        case "Merger": "Merging video and audio"
        case "VideoRemuxer": "Remuxing video"
        case "VideoConvertor": "Converting video"
        case "ThumbnailsConvertor": "Preparing cover"
        case "Exec": "Processing cover"
        case "EmbedThumbnail": "Embedding cover"
        case "Metadata": "Writing tags"
        case "MetadataParser", "MetadataFromField", "MetadataFromTitle": "Reading tags"
        case "SponsorBlock": "Checking SponsorBlock"
        case "ModifyChapters": "Removing segments"
        case "EmbedSubtitle": "Embedding subtitles"
        case "SubtitlesConvertor": "Converting subtitles"
        case "MoveFiles": "Moving file"
        case let name where name.hasPrefix("Fixup"): localized("Fixing up file")
        default: postprocessor.isEmpty ? localized("Processing") : postprocessor
        }
    }
}

/// `YTDLP_DONE`: the item's final file is in place.
public struct ItemDone: Sendable, Equatable, Decodable {
    public var id: String?
    public var title: String?
    public var filepath: String?
    /// Final extension (m4a, mp3, opus, mp4, mkv…).
    public var ext: String?
    /// *Source* audio codec as downloaded (e.g. "mp4a.40.2", "opus").
    public var acodec: String?
    /// Source video codec; "none" for audio-only downloads.
    public var vcodec: String?
    public var formatID: String?
    /// Source audio bitrate in kbps.
    public var abr: Double?

    public init(id: String? = nil, title: String? = nil, filepath: String? = nil, ext: String? = nil,
                acodec: String? = nil, vcodec: String? = nil, formatID: String? = nil, abr: Double? = nil) {
        self.id = id
        self.title = title
        self.filepath = filepath
        self.ext = ext
        self.acodec = acodec
        self.vcodec = vcodec
        self.formatID = formatID
        self.abr = abr
    }

    enum CodingKeys: String, CodingKey {
        case id, title, filepath, ext, acodec, vcodec, abr
        case formatID = "format_id"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexibleString(.id)
        title = c.flexibleString(.title)
        filepath = c.flexibleString(.filepath)
        ext = c.flexibleString(.ext)
        acodec = c.flexibleString(.acodec)
        vcodec = c.flexibleString(.vcodec)
        formatID = c.flexibleString(.formatID)
        abr = c.flexibleDouble(.abr)
    }

    /// Quality badge for this item; pass the job's effective preset format.
    public func quality(for format: OutputFormat?) -> QualityVerdict {
        QualityVerdict.evaluate(self, format: format)
    }
}

/// `YTDLP_LIST`: a list was worked through to its end (albums of a Releases tab report theirs, too).
public struct ListEnd: Sendable, Equatable, Decodable {
    public var id: String?
    public var webpageURL: String?

    public init(id: String? = nil, webpageURL: String? = nil) {
        self.id = id
        self.webpageURL = webpageURL
    }

    enum CodingKeys: String, CodingKey {
        case id
        case webpageURL = "webpage_url"
    }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.flexibleString(.id)
        webpageURL = c.flexibleString(.webpageURL)
    }
}

/// Any other line: kept in the job log (last 500 lines) and fed to `ErrorInterpreter`.
public struct LogLine: Sendable, Equatable {
    public enum Level: String, Sendable, Equatable {
        case error, warning, info
    }

    public var level: Level
    /// The line as yt-dlp printed it.
    public var text: String

    /// yt-dlp's usage errors (a typo in the extra arguments) start with the program's
    /// name: "yt-dlp: error:", "yt-dlp_macos: error:".
    public static func isUsageError(_ text: String) -> Bool {
        text.range(of: #"^\S+: error: "#, options: .regularExpression) != nil
    }

    public init(_ text: String) {
        self.text = text
        if text.hasPrefix("ERROR:") || Self.isUsageError(text) {
            level = .error
        } else if text.hasPrefix("WARNING:") {
            level = .warning
        } else {
            level = .info
        }
    }

    /// The line without its "ERROR: " / "WARNING: " / "yt-dlp: error: " prefix.
    public var message: String {
        for prefix in ["ERROR:", "WARNING:"] where text.hasPrefix(prefix) {
            return String(text.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        if let range = text.range(of: #"^\S+: error: "#, options: .regularExpression) { return String(text[range.upperBound...]) }
        return text.trimmingCharacters(in: .whitespaces)
    }
}

/// Turns raw output lines into `ProtocolEvent`s. Never throws: anything it
/// cannot decode becomes a log line.
public enum LineProtocolParser {
    static let itemPrefix = "YTDLP_ITEM "
    static let progressPrefix = "YTDLP_PROGRESS "
    static let postprocessPrefix = "YTDLP_PP "
    static let donePrefix = "YTDLP_DONE "
    static let listPrefix = "YTDLP_LIST "

    public static func parse(_ rawLine: String) -> ProtocolEvent {
        let line = rawLine.trimmingCharacters(in: .newlines)
        if let event = decode(line, prefix: progressPrefix, as: DownloadProgress.self) { return .progress(event) }
        if let event = decode(line, prefix: postprocessPrefix, as: PostprocessStep.self) { return .postprocess(event) }
        if let event = decode(line, prefix: itemPrefix, as: ItemStart.self) { return .item(event) }
        if let event = decode(line, prefix: donePrefix, as: ItemDone.self) { return .done(event) }
        if let event = decode(line, prefix: listPrefix, as: ListEnd.self) { return .listEnd(event) }
        return .log(LogLine(line))
    }

    /// Splits a chunk of output into lines (handles \n, \r\n and stray \r).
    public static func lines(in text: String) -> [String] {
        text.split(omittingEmptySubsequences: true) { $0 == "\n" || $0 == "\r" || $0 == "\r\n" }.map(String.init)
    }

    private static func decode<T: Decodable>(_ line: String, prefix: String, as type: T.Type) -> T? {
        guard line.hasPrefix(prefix) else { return nil }
        let json = Data(line.dropFirst(prefix.count).utf8)
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true // tolerates NaN/Infinity that Python's json.dumps can emit
        return try? decoder.decode(T.self, from: json)
    }
}

// MARK: - Tolerant decoding (numbers may arrive as Int, Double or String; keys may be missing or null)

extension KeyedDecodingContainer {
    func flexibleString(_ key: Key) -> String? {
        if let value = try? decodeIfPresent(String.self, forKey: key) { return value }
        if let value = try? decodeIfPresent(Double.self, forKey: key) {
            return value.rounded() == value && abs(value) < 1e15 ? String(Int64(value)) : String(value)
        }
        return nil
    }

    func flexibleDouble(_ key: Key) -> Double? {
        if let value = try? decodeIfPresent(Double.self, forKey: key) { return value.isFinite ? value : nil }
        if let text = try? decodeIfPresent(String.self, forKey: key), let value = Double(text) { return value.isFinite ? value : nil }
        return nil
    }

    func flexibleInt64(_ key: Key) -> Int64? {
        guard let value = flexibleDouble(key), abs(value) < 9e18 else { return nil }
        return Int64(value.rounded())
    }

    func flexibleInt(_ key: Key) -> Int? {
        flexibleInt64(key).flatMap { Int(exactly: $0) }
    }
}
