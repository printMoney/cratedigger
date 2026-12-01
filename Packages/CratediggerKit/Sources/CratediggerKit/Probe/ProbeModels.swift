import Foundation

/// One video or track as `yt-dlp -J` describes it, including the format the
/// chosen preset would download (SPEC §11 "Probe").
public struct ProbeItem: Sendable, Hashable, Codable {
    public var id: String
    public var title: String
    public var uploader: String?
    public var channel: String?
    public var channelID: String?
    /// Seconds.
    public var duration: Double?
    /// yyyyMMdd.
    public var uploadDate: String?
    public var releaseYear: Int?
    public var artist: String?
    public var album: String?
    public var webpageURL: URL?
    public var extractor: String?
    public var thumbnailURL: URL?
    public var liveStatus: String?
    public var availability: String?
    public var categories: [String] = []
    // The selected format(s).
    public var formatID: String?
    public var ext: String?
    public var acodec: String?
    public var vcodec: String?
    /// Audio bitrate, kbps.
    public var abr: Double?
    public var height: Int?
    public var filesize: Int64?

    /// The source is lossless (flac/alac/wav/aiff): an M4A job switches to ALAC (SPEC §7).
    public var isLossless: Bool {
        guard let codec = acodec?.lowercased() else { return false }
        return ["flac", "alac", "wav", "aiff"].contains { codec.hasPrefix($0) } || codec.hasPrefix("pcm")
    }

    /// Fields for the filename preview (`TemplatePreview`).
    public var templateFields: [String: TemplateValue] {
        var fields: [String: TemplateValue] = ["id": .string(id), "title": .string(title)]
        if let uploader { fields["uploader"] = .string(uploader) }
        if let channel { fields["channel"] = .string(channel) }
        if let artist { fields["artist"] = .string(artist) }
        if let album { fields["album"] = .string(album) }
        if let uploadDate { fields["upload_date"] = .string(uploadDate) }
        if let duration { fields["duration"] = .double(duration) }
        if let releaseYear { fields["release_year"] = .int(releaseYear) }
        if let ext { fields["ext"] = .string(ext) }
        return fields
    }

    public init(id: String, title: String) {
        self.id = id
        self.title = title
    }
}

/// A flat playlist entry (`--flat-playlist`): enough for the item picker.
public struct ProbeEntry: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var title: String?
    public var duration: Double?
    public var url: URL?

    public init(id: String, title: String? = nil, duration: Double? = nil, url: URL? = nil) {
        self.id = id
        self.title = title
        self.duration = duration
        self.url = url
    }
}

/// A playlist, album, channel tab or search as `yt-dlp --flat-playlist -J` describes it.
public struct ProbeCollection: Sendable, Hashable, Codable {
    public var id: String
    public var title: String
    public var uploader: String?
    public var channel: String?
    public var channelID: String?
    public var webpageURL: URL?
    public var extractor: String?
    public var thumbnailURL: URL?
    /// `playlist_count`, or the number of entries.
    public var entryCount: Int
    public var entries: [ProbeEntry]
    /// Some entries are themselves playlists (a channel's Releases tab: one per album).
    public var hasNestedPlaylists: Bool = false

    public init(id: String, title: String, entryCount: Int, entries: [ProbeEntry] = []) {
        self.id = id
        self.title = title
        self.entryCount = entryCount
        self.entries = entries
    }
}

public enum ProbeResult: Sendable, Hashable {
    case item(ProbeItem)
    case collection(ProbeCollection)

    public var title: String {
        switch self {
        case let .item(item): item.title
        case let .collection(collection): collection.title
        }
    }

    public var thumbnailURL: URL? {
        switch self {
        case let .item(item): item.thumbnailURL
        case let .collection(collection): collection.thumbnailURL
        }
    }

    public var itemCount: Int {
        switch self {
        case .item: 1
        case let .collection(collection): collection.entryCount
        }
    }
}

public enum ProbeError: Error, Equatable, CustomStringConvertible {
    case failed(Diagnosis?)
    case unreadableOutput

    public var description: String {
        switch self {
        case let .failed(diagnosis): diagnosis.map { "\($0.title): \($0.message)" } ?? localized("yt-dlp couldn't read this link.")
        case .unreadableOutput: localized("yt-dlp's answer couldn't be read.")
        }
    }
}

/// Turns `yt-dlp -J` output into `ProbeResult`.
public enum ProbeParser {
    public static func parse(_ data: Data) throws(ProbeError) -> ProbeResult {
        guard let object = try? JSONSerialization.jsonObject(with: data), let json = object as? [String: Any] else {
            throw .unreadableOutput
        }
        let type = json["_type"] as? String
        if type == "playlist" || json["entries"] is [Any] {
            return .collection(collection(json))
        }
        return .item(item(json))
    }

    static func item(_ json: [String: Any]) -> ProbeItem {
        var item = ProbeItem(id: string(json, "id") ?? "", title: string(json, "title") ?? string(json, "fulltitle") ?? localized("Untitled"))
        item.uploader = string(json, "uploader")
        item.channel = string(json, "channel")
        item.channelID = string(json, "channel_id")
        item.duration = double(json, "duration")
        item.uploadDate = string(json, "upload_date")
        item.releaseYear = double(json, "release_year").map { Int($0) }
        item.artist = string(json, "artist") ?? (json["artists"] as? [String])?.joined(separator: ", ")
        item.album = string(json, "album")
        item.webpageURL = string(json, "webpage_url").flatMap(URL.init(string:))
        item.extractor = string(json, "extractor_key")
        item.thumbnailURL = string(json, "thumbnail").flatMap(URL.init(string:)) ?? bestThumbnail(json)
        item.liveStatus = string(json, "live_status")
        item.availability = string(json, "availability")
        item.categories = json["categories"] as? [String] ?? []
        item.formatID = string(json, "format_id")
        item.ext = string(json, "ext")
        // Merged downloads (video + audio): read codecs and sizes from the parts.
        if let parts = json["requested_formats"] as? [[String: Any]], !parts.isEmpty {
            item.vcodec = parts.compactMap { meaningful(string($0, "vcodec")) }.first
            item.acodec = parts.compactMap { meaningful(string($0, "acodec")) }.first
            item.abr = parts.compactMap { meaningful(string($0, "acodec")) == nil ? nil : double($0, "abr") }.first
            item.height = parts.compactMap { double($0, "height").map { Int($0) } }.first
            let sizes = parts.map { double($0, "filesize") ?? double($0, "filesize_approx") }
            item.filesize = sizes.contains(nil) ? nil : Int64(sizes.compactMap { $0 }.reduce(0, +))
        } else {
            item.vcodec = string(json, "vcodec")
            item.acodec = string(json, "acodec")
            item.abr = double(json, "abr")
            item.height = double(json, "height").map { Int($0) }
            item.filesize = (double(json, "filesize") ?? double(json, "filesize_approx")).map { Int64($0) }
        }
        return item
    }

    static func collection(_ json: [String: Any]) -> ProbeCollection {
        let entries = (json["entries"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        var collection = ProbeCollection(
            id: string(json, "id") ?? "",
            title: string(json, "title") ?? localized("Untitled"),
            entryCount: double(json, "playlist_count").map { Int($0) } ?? entries.count,
            entries: entries.compactMap(entry)
        )
        collection.uploader = string(json, "uploader")
        collection.channel = string(json, "channel")
        collection.channelID = string(json, "channel_id")
        collection.webpageURL = string(json, "webpage_url").flatMap(URL.init(string:))
        collection.extractor = string(json, "extractor_key")
        collection.thumbnailURL = squareThumbnail(json) ?? bestThumbnail(json)
        collection.hasNestedPlaylists = entries.contains {
            (string($0, "_type") == "url" && (string($0, "ie_key") ?? "").hasSuffix("Tab")) || $0["entries"] != nil
        }
        return collection
    }

    /// Some lists give no IDs and titles (Bandcamp discographies): the link stands in for them.
    static func entry(_ json: [String: Any]) -> ProbeEntry? {
        let link = string(json, "url")
        guard let id = string(json, "id") ?? link else { return nil }
        let url = link.flatMap(URL.init(string:))
        let title = string(json, "title") ?? (id == link ? url?.lastPathComponent.replacingOccurrences(of: "-", with: " ") : nil)
        return ProbeEntry(id: id, title: title, duration: double(json, "duration"), url: url)
    }

    // MARK: - Helpers

    static func string(_ json: [String: Any], _ key: String) -> String? {
        if let value = json[key] as? String, !value.isEmpty { return value }
        return nil
    }

    static func double(_ json: [String: Any], _ key: String) -> Double? {
        // JSON true/false also bridge to NSNumber: skip them.
        if let value = json[key] as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID() {
            let number = value.doubleValue
            return number.isFinite ? number : nil
        }
        if let text = json[key] as? String { return Double(text) }
        return nil
    }

    static func meaningful(_ codec: String?) -> String? {
        guard let codec, codec != "none", !codec.isEmpty else { return nil }
        return codec
    }

    /// The largest thumbnail with known size, else the last one listed (yt-dlp sorts by preference).
    static func bestThumbnail(_ json: [String: Any]) -> URL? {
        let thumbnails = (json["thumbnails"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        let sized = thumbnails.filter { double($0, "width") != nil && double($0, "height") != nil }
        let best = sized.max { (double($0, "width")! * double($0, "height")!) < (double($1, "width")! * double($1, "height")!) }
            ?? thumbnails.last
        return best.flatMap { string($0, "url") }.flatMap(URL.init(string:))
    }

    /// Channels list wide banners and a square avatar: the avatar suits a music card.
    static func squareThumbnail(_ json: [String: Any]) -> URL? {
        let thumbnails = (json["thumbnails"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
        let square = thumbnails.filter {
            guard let width = double($0, "width"), let height = double($0, "height") else { return false }
            return width == height && width >= 200
        }
        return square.max { double($0, "width")! < double($1, "width")! }.flatMap { string($0, "url") }.flatMap(URL.init(string:))
    }
}
