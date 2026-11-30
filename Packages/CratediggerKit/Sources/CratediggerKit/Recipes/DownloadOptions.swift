import Foundation

public enum Numbering: String, Codable, Sendable, CaseIterable {
    /// Chosen from the link kind: none for singles, playlist order, chronological for channels.
    case automatic, none, playlistOrder, chronological, uploadDate
}

public enum CoverMode: String, Codable, Sendable, CaseIterable {
    /// Trim bars and crop when a square is detected; otherwise keep the image.
    case auto
    /// Always square (centre crop as a last resort).
    case square
    /// Embed the thumbnail as-is (no hook).
    case original
}

public enum Pace: String, Codable, Sendable, CaseIterable {
    /// Balanced for more than 50 items, otherwise Fast.
    case automatic, fast, balanced, gentle
}

public enum MP3Quality: String, Codable, Sendable, CaseIterable {
    /// VBR V0 (`--audio-quality 0`).
    case v0
    /// CBR 320 kbps, for CDJs.
    case cbr320
}

public enum LosslessCodec: String, Codable, Sendable, CaseIterable {
    case alac, flac
}

public enum ResolutionCap: Int, Codable, Sendable, CaseIterable {
    case none = 0, p720 = 720, p1080 = 1080, p1440 = 1440, p2160 = 2160
}

public struct SubtitleOptions: Codable, Sendable, Hashable {
    /// yt-dlp language patterns, e.g. ["en.*", "de"]. Empty = no subtitles.
    public var languages: [String] = []
    public var includeAutomatic = false

    public init(languages: [String] = [], includeAutomatic: Bool = false) {
        self.languages = languages
        self.includeAutomatic = includeAutomatic
    }
}

/// Filters for channel/playlist jobs, turned into one `--match-filters` expression.
/// Keeps the global numbering intact (no `--playlist-items`).
public struct FilterOptions: Codable, Sendable, Hashable {
    /// yyyyMMdd, inclusive.
    public var uploadedOnOrAfter: String?
    public var uploadedOnOrBefore: String?
    /// Seconds.
    public var minDuration: Int?
    public var maxDuration: Int?
    public var titleContains: String?
    public var titleExcludes: String?
    /// Hand-picked items from the item picker; nil = all.
    public var selectedIDs: [String]?
    public var maxDownloads: Int?

    public init() {}

    public var isEmpty: Bool { self == FilterOptions() }
}

/// Everything the Options sheet can change. Stored inside presets (JSON).
public struct DownloadOptions: Codable, Sendable, Hashable {
    public var numbering: Numbering = .automatic
    public var cover: CoverMode = .auto
    public var tidyTitles = true
    public var yearFromTitle = true
    public var albumFromChannel = true
    public var descriptionInComment = false
    public var clearGenre = false
    public var filters = FilterOptions()
    public var subtitles = SubtitleOptions()
    public var sponsorBlock = false
    public var pace: Pace = .automatic
    /// Split shell-style, never run through a shell.
    public var extraArguments = ""
    public var appendID = false
    public var datePrefix = false
    /// Full custom `-o` template (no folders); nil = standard.
    public var customTemplate: String?
    public var mp3Quality: MP3Quality = .v0
    public var losslessCodec: LosslessCodec = .alac
    public var resolutionCap: ResolutionCap = .none
    public var embedChapters = true
    public var saveCoverFile = false

    public init() {}

    enum CodingKeys: String, CodingKey {
        case numbering, cover, tidyTitles, yearFromTitle, albumFromChannel, descriptionInComment, clearGenre
        case filters, subtitles, sponsorBlock, pace, extraArguments, appendID, datePrefix, customTemplate
        case mp3Quality, losslessCodec, resolutionCap, embedChapters, saveCoverFile
    }

    /// Tolerant decoding: missing or unknown values fall back to defaults, so presets
    /// exported by older or newer versions still load.
    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = DownloadOptions()
        numbering = c.value(.numbering, default: d.numbering)
        cover = c.value(.cover, default: d.cover)
        tidyTitles = c.value(.tidyTitles, default: d.tidyTitles)
        yearFromTitle = c.value(.yearFromTitle, default: d.yearFromTitle)
        albumFromChannel = c.value(.albumFromChannel, default: d.albumFromChannel)
        descriptionInComment = c.value(.descriptionInComment, default: d.descriptionInComment)
        clearGenre = c.value(.clearGenre, default: d.clearGenre)
        filters = c.value(.filters, default: d.filters)
        subtitles = c.value(.subtitles, default: d.subtitles)
        sponsorBlock = c.value(.sponsorBlock, default: d.sponsorBlock)
        pace = c.value(.pace, default: d.pace)
        extraArguments = c.value(.extraArguments, default: d.extraArguments)
        appendID = c.value(.appendID, default: d.appendID)
        datePrefix = c.value(.datePrefix, default: d.datePrefix)
        customTemplate = c.value(.customTemplate, default: d.customTemplate)
        mp3Quality = c.value(.mp3Quality, default: d.mp3Quality)
        losslessCodec = c.value(.losslessCodec, default: d.losslessCodec)
        resolutionCap = c.value(.resolutionCap, default: d.resolutionCap)
        embedChapters = c.value(.embedChapters, default: d.embedChapters)
        saveCoverFile = c.value(.saveCoverFile, default: d.saveCoverFile)
    }
}

/// App-wide network settings (Settings ▸ Network).
public struct NetworkOptions: Codable, Sendable, Hashable {
    /// The browsers yt-dlp can read cookies from (`--help`, 2026.11.23); any other name
    /// would stop every download with a usage error.
    public static let supportedBrowsers = ["safari", "firefox", "chrome", "edge", "brave", "vivaldi", "opera", "chromium", "whale"]

    public enum Cookies: Codable, Sendable, Hashable {
        case none
        /// `--cookies-from-browser <name>` (firefox, chrome, safari, brave, edge, …).
        case browser(String)
        /// `--cookies <file>` (Netscape cookies.txt).
        case file(String)
    }

    /// yt-dlp rate syntax, e.g. "2M" or "500K"; nil = unlimited.
    public var rateLimit: String?
    public var proxy: String?
    public var cookies: Cookies = .none

    public init(rateLimit: String? = nil, proxy: String? = nil, cookies: Cookies = .none) {
        self.rateLimit = rateLimit
        self.proxy = proxy
        self.cookies = cookies
    }
}

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, default fallback: T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback
    }
}
