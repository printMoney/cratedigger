import Foundation

/// Site a link belongs to (offline, from the host name).
public enum Site: String, Codable, Sendable, CaseIterable {
    case youtube, youtubeMusic, soundcloud, bandcamp, mixcloud, vimeo, archiveOrg
    case twitch, x, instagram, tiktok, reddit, dailymotion, bilibili, other

    public var displayName: String {
        switch self {
        case .youtube: "YouTube"
        case .youtubeMusic: "YouTube Music"
        case .soundcloud: "SoundCloud"
        case .bandcamp: "Bandcamp"
        case .mixcloud: "Mixcloud"
        case .vimeo: "Vimeo"
        case .archiveOrg: "Internet Archive"
        case .twitch: "Twitch"
        case .x: "X"
        case .instagram: "Instagram"
        case .tiktok: "TikTok"
        case .reddit: "Reddit"
        case .dailymotion: "Dailymotion"
        case .bilibili: "Bilibili"
        case .other: localized("Web")
        }
    }

    /// Hosts whose links default to Music mode (SPEC §6).
    public var isMusicHost: Bool {
        switch self {
        case .youtubeMusic, .soundcloud, .bandcamp, .mixcloud: true
        default: false
        }
    }
}

/// What a link points at. Decides numbering, folder and tag defaults.
public enum LinkKind: String, Codable, Sendable, CaseIterable {
    /// One video, song or track.
    case single
    /// A curated list (playlist, SoundCloud set): playlist-order numbering.
    case playlist
    /// An album: track order, album tags from the playlist.
    case album
    /// A channel/artist upload list: archive mode with chronological numbering.
    case channel
    /// A list of albums (YouTube Music artist, Releases tab, Bandcamp discography).
    case artistReleases
    /// "Search YouTube for …".
    case search
    /// Any other http(s) URL: let yt-dlp try; the probe decides.
    case unknown

    public var isCollection: Bool {
        switch self {
        case .playlist, .album, .channel, .artistReleases: true
        case .single, .search, .unknown: false
        }
    }
}

/// Special YouTube list types found in `list=` parameters.
public enum ListKind: String, Codable, Sendable {
    case playlist, album, mix, watchLater, liked, likedMusic, uploads, favorites

    /// Private lists that only work with the user's cookies.
    public var requiresCookies: Bool { [.watchLater, .liked, .likedMusic].contains(self) }
}

/// Channel tabs offered in the tab picker (SPEC §6).
public enum ChannelTab: String, Codable, Sendable, CaseIterable {
    case videos, releases, shorts, streams, playlists, podcasts

    public var displayName: String {
        switch self {
        case .videos: localized("Videos")
        case .releases: localized("Releases")
        case .shorts: localized("Shorts")
        case .streams: localized("Live")
        case .playlists: localized("Playlists")
        case .podcasts: localized("Podcasts")
        }
    }
}

/// Result of offline classification.
public struct Classification: Equatable, Sendable {
    public var url: URL
    public var site: Site
    public var kind: LinkKind
    public var videoID: String?
    public var listID: String?
    public var listKind: ListKind?
    public var channelTab: ChannelTab?
    /// For a single video opened from a playlist: the whole playlist ("Whole playlist (N)").
    public var playlistURL: URL?
    /// Short links (on.soundcloud.com, dai.ly, vm.tiktok.com …) resolve during the probe.
    public var isShortLink: Bool = false
    public var searchQuery: String?

    public var requiresCookies: Bool {
        guard let listKind, listKind.requiresCookies else { return false }
        return kind != .single
    }

    /// Text for the kind chip, e.g. "YouTube channel".
    public var kindLabel: String {
        let site = site.displayName
        switch kind {
        case .single:
            return site.contains("YouTube") ? localized("\(site) video") : localized("\(site) track")
        case .playlist: return listKind == .mix ? localized("\(site) mix") : localized("\(site) playlist")
        case .album: return localized("\(site) album")
        case .channel: return localized("\(site) channel")
        case .artistReleases: return localized("\(site) releases")
        case .search: return localized("YouTube search")
        case .unknown: return localized("\(site) link")
        }
    }
}

/// Maps host names to sites.
enum KnownHost {
    static func site(for host: String) -> Site? {
        let host = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        switch host {
        case "youtube.com", "m.youtube.com", "youtu.be", "youtube-nocookie.com": return .youtube
        case "music.youtube.com": return .youtubeMusic
        case "soundcloud.com", "m.soundcloud.com", "on.soundcloud.com": return .soundcloud
        case "mixcloud.com", "m.mixcloud.com": return .mixcloud
        case "vimeo.com", "player.vimeo.com": return .vimeo
        case "archive.org": return .archiveOrg
        case "twitch.tv", "m.twitch.tv", "clips.twitch.tv": return .twitch
        case "x.com", "twitter.com", "mobile.twitter.com", "mobile.x.com": return .x
        case "instagram.com": return .instagram
        case "tiktok.com", "m.tiktok.com", "vm.tiktok.com", "vt.tiktok.com": return .tiktok
        case "reddit.com", "old.reddit.com", "new.reddit.com", "v.redd.it", "redd.it": return .reddit
        case "dailymotion.com", "dai.ly": return .dailymotion
        case "bilibili.com", "m.bilibili.com", "space.bilibili.com", "b23.tv": return .bilibili
        default:
            if host.hasSuffix(".bandcamp.com") { return .bandcamp }
            if host.hasSuffix(".youtube.com") { return .youtube }
            return nil
        }
    }
}

/// Instant, offline link classification (SPEC §6). No network, no AI.
public enum URLClassifier {
    /// Classifies pasted text: a link, a `ytsearch` query, or nil.
    public static func classify(_ input: String) -> Classification? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let query = searchQuery(fromPrefixed: trimmed) {
            return search(query)
        }
        guard let url = URLNormalizer.normalize(trimmed) else { return nil }
        return classify(url: url)
    }

    /// A "Search YouTube for …" classification.
    public static func search(_ query: String) -> Classification {
        var components = URLComponents(string: "https://www.youtube.com/results")!
        components.queryItems = [URLQueryItem(name: "search_query", value: query)]
        return Classification(url: components.url!, site: .youtube, kind: .search, searchQuery: query)
    }

    /// `ytsearch:foo`, `ytsearch20:foo` → "foo".
    static func searchQuery(fromPrefixed text: String) -> String? {
        guard text.lowercased().hasPrefix("ytsearch"),
              let colon = text.firstIndex(of: ":") else { return nil }
        let count = text[text.index(text.startIndex, offsetBy: 8)..<colon]
        guard count.allSatisfy(\.isNumber) else { return nil }
        let query = text[text.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return query.isEmpty ? nil : query
    }

    /// Classifies an already normalized URL.
    public static func classify(url: URL) -> Classification {
        let host = (url.host() ?? "").lowercased()
        let site = KnownHost.site(for: host) ?? .other
        let segments = url.pathComponents.filter { $0 != "/" }.map { $0.removingPercentEncoding ?? $0 }
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let parts = Parts(url: url, host: host, site: site, segments: segments, query: query)

        switch site {
        case .youtube, .youtubeMusic: return youtube(parts)
        case .soundcloud: return soundcloud(parts)
        case .bandcamp: return bandcamp(parts)
        case .mixcloud: return mixcloud(parts)
        case .vimeo: return vimeo(parts)
        case .archiveOrg:
            // An item is one file or a whole album (a playlist): the probe decides.
            return parts.result(.unknown)
        case .twitch: return twitch(parts)
        case .x: return parts.result(segments.count >= 3 && segments[1] == "status" ? .single : .unknown)
        case .instagram:
            let single = ["p", "reel", "reels", "tv"].contains(segments.first ?? "") && segments.count >= 2
            return parts.result(single ? .single : .unknown)
        case .tiktok: return tiktok(parts)
        case .reddit: return reddit(parts)
        case .dailymotion: return dailymotion(parts)
        case .bilibili: return bilibili(parts)
        case .other: return parts.result(.unknown)
        }
    }

    struct Parts {
        let url: URL
        let host: String
        let site: Site
        let segments: [String]
        let query: [URLQueryItem]

        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        var first: String { segments.first?.lowercased() ?? "" }
        func segment(_ index: Int) -> String? { segments.indices.contains(index) ? segments[index] : nil }

        func result(_ kind: LinkKind, shortLink: Bool = false) -> Classification {
            Classification(url: url, site: site, kind: kind, isShortLink: shortLink)
        }
    }

    // MARK: - YouTube

    static func listKind(for id: String) -> ListKind {
        switch id {
        case "WL": return .watchLater
        case "LL": return .liked
        case "LM": return .likedMusic
        default:
            if id.hasPrefix("OLAK5uy_") { return .album }
            if id.hasPrefix("RD") { return .mix }
            if id.hasPrefix("UU") { return .uploads }
            if id.hasPrefix("FL") { return .favorites }
            return .playlist
        }
    }

    static func youtube(_ parts: Parts) -> Classification {
        var result = parts.result(.unknown)
        let segments = parts.segments
        switch parts.first {
        case "watch":
            guard let id = parts.value("v") else { return result }
            result.kind = .single
            result.videoID = id
            if let list = parts.value("list"), !list.isEmpty {
                result.listID = list
                let kind = listKind(for: list)
                result.listKind = kind
                if kind != .mix {
                    result.playlistURL = playlistURL(list: list, music: parts.site == .youtubeMusic)
                }
            }
            return result
        case "playlist":
            guard let list = parts.value("list"), !list.isEmpty else { return result }
            let kind = listKind(for: list)
            result.listID = list
            result.listKind = kind
            result.kind = kind == .album ? .album : .playlist
            return result
        case "browse":
            guard let id = parts.segment(1) else { return result }
            if id.hasPrefix("MPREb_") {
                result.kind = .album
                result.listKind = .album
            } else if id.hasPrefix("VL") {
                let list = String(id.dropFirst(2))
                result.kind = listKind(for: list) == .album ? .album : .playlist
                result.listID = list
                result.listKind = listKind(for: list)
            }
            return result
        case "results":
            guard let query = parts.value("search_query") ?? parts.value("q"), !query.isEmpty else { return result }
            result.kind = .search
            result.searchQuery = query
            return result
        case "clip":
            result.kind = .single
            return result
        default:
            break
        }
        // Channels: /@handle, /channel/UC…, /c/name, /user/name (+ tab)
        guard let base = URLNormalizer.channelBaseLength(segments) else { return result }
        let tabText = parts.segment(base)?.lowercased()
        if parts.site == .youtubeMusic {
            // music.youtube.com/channel/UC… is an artist page: albums as sub-playlists.
            result.kind = .artistReleases
            result.channelTab = .releases
            return result
        }
        if tabText == "live" {
            result.kind = .single // the channel's current live stream
            return result
        }
        guard let tab = ChannelTab(rawValue: tabText ?? "videos") else { return result }
        result.channelTab = tab
        switch tab {
        case .releases: result.kind = .artistReleases
        case .playlists: result.kind = .artistReleases
        case .videos, .shorts, .streams, .podcasts: result.kind = .channel
        }
        return result
    }

    static func playlistURL(list: String, music: Bool) -> URL? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = music ? "music.youtube.com" : "www.youtube.com"
        components.path = "/playlist"
        components.queryItems = [URLQueryItem(name: "list", value: list)]
        return components.url
    }

    // MARK: - Other sites

    static let soundcloudReserved: Set<String> = [
        "discover", "stream", "charts", "search", "you", "upload", "pages", "terms-of-use",
        "jobs", "mobile", "people", "messages", "notifications", "settings", "feed", "signin",
    ]

    static func soundcloud(_ parts: Parts) -> Classification {
        if parts.host == "on.soundcloud.com" { return parts.result(.unknown, shortLink: true) }
        let s = parts.segments
        guard let user = s.first, !soundcloudReserved.contains(user.lowercased()) else {
            if parts.first == "discover", s.count >= 3, s[1] == "sets" { return parts.result(.playlist) }
            return parts.result(.unknown)
        }
        _ = user
        guard s.count >= 2 else { return parts.result(.channel) } // artist page
        switch s[1].lowercased() {
        case "tracks": return parts.result(.channel)
        case "sets":
            return parts.result(s.count >= 3 ? .playlist : .artistReleases)
        case "albums": return parts.result(.artistReleases)
        case "likes", "reposts", "popular-tracks", "toptracks": return parts.result(.playlist)
        case "followers", "following", "comments": return parts.result(.unknown)
        default: return parts.result(.single)
        }
    }

    static func bandcamp(_ parts: Parts) -> Classification {
        switch parts.first {
        case "track": return parts.result(parts.segments.count >= 2 ? .single : .unknown)
        case "album": return parts.result(parts.segments.count >= 2 ? .album : .unknown)
        case "", "music": return parts.result(.artistReleases)
        default: return parts.result(.unknown)
        }
    }

    static func mixcloud(_ parts: Parts) -> Classification {
        let s = parts.segments
        guard !s.isEmpty else { return parts.result(.unknown) }
        if ["discover", "categories", "search", "upload", "live", "select"].contains(s[0].lowercased()) {
            return parts.result(.unknown)
        }
        guard s.count >= 2 else { return parts.result(.channel) }
        switch s[1].lowercased() {
        case "uploads": return parts.result(.channel)
        case "favorites", "listens", "playlists", "stream": return parts.result(.playlist)
        default: return parts.result(.single)
        }
    }

    static func vimeo(_ parts: Parts) -> Classification {
        let s = parts.segments
        if parts.host == "player.vimeo.com" {
            return parts.result(s.first == "video" && s.count >= 2 ? .single : .unknown)
        }
        guard let first = s.first else { return parts.result(.unknown) }
        if first.allSatisfy(\.isNumber) { return parts.result(.single) }
        switch first.lowercased() {
        case "channels", "showcase", "album", "groups":
            if s.count >= 3, s.last?.allSatisfy(\.isNumber) == true { return parts.result(.single) }
            return parts.result(s.count >= 2 ? .playlist : .unknown)
        default:
            if s.count >= 2, s[1].allSatisfy(\.isNumber) { return parts.result(.single) } // user/123 unlisted
            return parts.result(.channel)
        }
    }

    static func twitch(_ parts: Parts) -> Classification {
        let s = parts.segments
        if parts.host == "clips.twitch.tv" { return parts.result(s.isEmpty ? .unknown : .single) }
        guard let first = s.first else { return parts.result(.unknown) }
        if first == "videos", s.count >= 2 { return parts.result(.single) }
        if s.count >= 2, s[1] == "clip" { return parts.result(.single) }
        if s.count >= 2, s[1] == "videos" { return parts.result(.channel) }
        return parts.result(s.count == 1 ? .single : .unknown) // live channel
    }

    static func tiktok(_ parts: Parts) -> Classification {
        if parts.host == "vm.tiktok.com" || parts.host == "vt.tiktok.com" {
            return parts.result(.unknown, shortLink: true)
        }
        let s = parts.segments
        guard let first = s.first, first.hasPrefix("@") else { return parts.result(.unknown) }
        if s.count >= 3, s[1] == "video" { return parts.result(.single) }
        return parts.result(s.count == 1 ? .channel : .unknown)
    }

    static func reddit(_ parts: Parts) -> Classification {
        if parts.host == "v.redd.it" { return parts.result(.single) }
        if parts.host == "redd.it" { return parts.result(.unknown, shortLink: true) }
        let s = parts.segments
        if s.count >= 4, s[0] == "r", s[2] == "comments" { return parts.result(.single) }
        return parts.result(.unknown)
    }

    static func dailymotion(_ parts: Parts) -> Classification {
        if parts.host == "dai.ly" { return parts.result(parts.segments.isEmpty ? .unknown : .single) }
        switch parts.first {
        case "video": return parts.result(.single)
        case "playlist": return parts.result(.playlist)
        case "": return parts.result(.unknown)
        default: return parts.result(parts.segments.count == 1 ? .channel : .unknown)
        }
    }

    static func bilibili(_ parts: Parts) -> Classification {
        if parts.host == "space.bilibili.com" { return parts.result(.channel) }
        if parts.host == "b23.tv" { return parts.result(.unknown, shortLink: true) }
        return parts.result(parts.first == "video" && parts.segments.count >= 2 ? .single : .unknown)
    }
}
