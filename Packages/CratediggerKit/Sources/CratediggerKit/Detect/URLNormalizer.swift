import Foundation

/// Cleans up a pasted link: adds a missing scheme, strips prose punctuation and
/// tracking parameters, and canonicalises YouTube URLs. Returns nil for anything
/// that is not an http(s) URL.
public enum URLNormalizer {
    /// Tracking parameters removed on known media sites (SPEC §6).
    static let mediaTrackingParameters: Set<String> = ["si", "feature", "pp", "ab_channel", "t", "fbclid", "gclid", "igshid", "igsh"]
    /// Tracking parameters removed everywhere.
    static let universalTrackingParameters: Set<String> = ["fbclid", "gclid", "igshid", "igsh", "mc_cid", "mc_eid", "yclid"]

    static let youtubeChannelTabs: Set<String> = ["videos", "shorts", "streams", "releases", "playlists", "podcasts"]
    static let trailingPunctuation: Set<Character> = [".", ",", ";", ":", "!", "?", "'", "\"", "”", "’", "»", "…", ">"]
    /// Markdown emphasis (`*link*`, `_link_`): stripped at the end only when the text also
    /// started with it, because `_` is a valid last character of YouTube IDs and handles.
    static let emphasis: Set<Character> = ["*", "_"]

    public static func normalize(_ input: String) -> URL? {
        guard var text = cleanedCandidate(input) else { return nil }
        let lower = text.lowercased()
        if lower.hasPrefix("//") {
            text = "https:" + text
        } else if !lower.hasPrefix("http://") && !lower.hasPrefix("https://") {
            if lower.contains("://") { return nil } // ftp://, file://, javascript: …
            guard looksLikeHostAndPath(text) else { return nil }
            text = "https://" + text
        }
        guard var components = components(from: text),
              let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
              var host = components.host?.lowercased(), !host.isEmpty, host.contains(".")
        else { return nil }
        if host.hasSuffix(".") { host.removeLast() }
        components.scheme = scheme
        components.host = host
        components.user = nil
        components.password = nil

        if let site = KnownHost.site(for: host) {
            components.scheme = "https"
            if site == .youtube || site == .youtubeMusic {
                guard let canonical = canonicalYouTube(components) else { return nil }
                components = canonical
            } else if site == .soundcloud {
                components = canonicalSoundCloud(components)
            }
            components.fragment = nil
            removeQueryItems(from: &components) { name in
                mediaTrackingParameters.contains(name) || name.hasPrefix("utm_")
            }
        } else {
            removeQueryItems(from: &components) { name in
                universalTrackingParameters.contains(name) || name.hasPrefix("utm_")
            }
        }
        if components.path.isEmpty { components.path = "/" }
        return components.url
    }

    // MARK: - Cleanup of pasted prose

    /// Trims whitespace, wrapping brackets/quotes and trailing punctuation.
    static func cleanedCandidate(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        // A URL never starts with a quote, bracket or emphasis mark: drop them (closing ones go below).
        let leadingJunk: Set<Character> = ["\"", "'", "“", "‘", "«", "<", "(", "["]
        var emphasised = false
        while let first = text.first, leadingJunk.contains(first) || emphasis.contains(first) {
            if emphasis.contains(first) { emphasised = true }
            text.removeFirst()
        }
        while let last = text.last {
            if trailingPunctuation.contains(last) || (emphasised && emphasis.contains(last)) {
                text.removeLast()
            } else if last == ")" && text.count(of: "(") < text.count(of: ")") {
                text.removeLast()
            } else if last == "]" && text.count(of: "[") < text.count(of: "]") {
                text.removeLast()
            } else {
                break
            }
        }
        guard !text.isEmpty, !text.contains(where: { $0.isWhitespace }) else { return nil }
        return text
    }

    /// "youtube.com/watch?v=…", "www.example.org", "soundcloud.com/artist" — but not "hello".
    static func looksLikeHostAndPath(_ text: String) -> Bool {
        let hostPart = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
        let host = hostPart.split(separator: "?", maxSplits: 1).first.map(String.init) ?? hostPart
        let labels = host.split(separator: ".")
        guard labels.count >= 2, let tld = labels.last, tld.count >= 2,
              tld.allSatisfy({ $0.isLetter }) else { return false }
        return labels.allSatisfy { label in
            !label.isEmpty && label.allSatisfy { $0.isLetter || $0.isNumber || $0 == "-" }
        }
    }

    static func components(from text: String) -> URLComponents? {
        if let components = URLComponents(string: text) { return components }
        // Non-ASCII characters (Unicode handles): percent-encode and retry.
        var allowed = CharacterSet.urlQueryAllowed
        allowed.insert(charactersIn: "#")
        guard let encoded = text.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        return URLComponents(string: encoded)
    }

    static func removeQueryItems(from components: inout URLComponents, where shouldRemove: (String) -> Bool) {
        guard let items = components.queryItems else { return }
        let kept = items.filter { !shouldRemove($0.name.lowercased()) }
        components.queryItems = kept.isEmpty ? nil : kept
    }

    // MARK: - YouTube

    /// Canonical forms: www.youtube.com/watch?v=ID (also for youtu.be, /shorts, /live,
    /// /embed, nocookie), music.youtube.com kept, channel URLs get a tab (default /videos).
    static func canonicalYouTube(_ input: URLComponents) -> URLComponents? {
        var components = input
        let host = components.host ?? ""
        let segments = components.path.split(separator: "/").map(String.init)
        let query = components.queryItems ?? []
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }

        func watch(_ id: String, host: String = "www.youtube.com") -> URLComponents {
            var result = URLComponents()
            result.scheme = "https"
            result.host = host
            result.path = "/watch"
            var items = [URLQueryItem(name: "v", value: id)]
            if let list = value("list"), !list.isEmpty { items.append(URLQueryItem(name: "list", value: list)) }
            result.queryItems = items
            return result
        }

        if host == "youtu.be" {
            guard let id = segments.first, isVideoID(id) else { return nil }
            return watch(id)
        }
        let isMusic = host == "music.youtube.com"
        components.host = isMusic ? "music.youtube.com" : "www.youtube.com"

        guard let first = segments.first else { return components }
        switch first.lowercased() {
        case "shorts", "live", "embed", "v", "e":
            if segments.count >= 2, isVideoID(segments[1]) {
                return watch(segments[1], host: isMusic ? "music.youtube.com" : "www.youtube.com")
            }
            return components
        case "watch":
            if let id = value("v"), isVideoID(id) {
                return watch(id, host: isMusic ? "music.youtube.com" : "www.youtube.com")
            }
            return components
        default:
            break
        }
        // yt-dlp sends music.youtube.com artist pages to the channel's uploads ("YouTube Music
        // is not directly supported"); the artist's albums are the channel's Releases tab.
        if isMusic, ["channel", "browse"].contains(first.lowercased()), segments.count >= 2, segments[1].hasPrefix("UC") {
            var result = URLComponents()
            result.scheme = "https"
            result.host = "www.youtube.com"
            result.path = "/channel/\(segments[1])/releases"
            return result
        }
        if !isMusic, let channelBase = channelBaseLength(segments) {
            let base = segments.prefix(channelBase)
            let rest = Array(segments.dropFirst(channelBase))
            var tab = rest.first?.lowercased() ?? ""
            if tab.isEmpty || tab == "featured" { tab = "videos" }
            if youtubeChannelTabs.contains(tab) {
                components.path = "/" + (base + [tab]).joined(separator: "/")
                if tab != "playlists" { components.queryItems = nil }
            }
        }
        return components
    }

    /// soundcloud.com/<artist> means tracks *and reposts* to yt-dlp; an archive of the
    /// artist wants only their own uploads, which is /<artist>/tracks.
    static func canonicalSoundCloud(_ input: URLComponents) -> URLComponents {
        var components = input
        guard let host = components.host, ["soundcloud.com", "www.soundcloud.com", "m.soundcloud.com"].contains(host) else {
            return components
        }
        let segments = components.path.split(separator: "/").map(String.init)
        guard segments.count == 1, !URLClassifier.soundcloudReserved.contains(segments[0].lowercased()) else { return components }
        components.path = "/\(segments[0])/tracks"
        return components
    }

    /// The same channel with another tab (".../@name/videos" → ".../@name/releases"), or
    /// without one when `tab` is empty. Offered after "This channel does not have a videos
    /// tab": automatic "Topic" channels list their albums under Releases.
    public static func channelURL(_ url: URL, tab: String) -> URL? {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let host = components.host?.lowercased(), host == "www.youtube.com" || host == "youtube.com" else { return nil }
        let segments = components.path.split(separator: "/").map(String.init)
        guard let base = channelBaseLength(segments) else { return nil }
        components.path = "/" + (Array(segments.prefix(base)) + (tab.isEmpty ? [] : [tab])).joined(separator: "/")
        guard components.path != "/" + segments.joined(separator: "/") else { return nil }
        components.queryItems = nil
        components.fragment = nil
        return components.url
    }

    /// Number of path segments that identify a channel: ["@handle"] → 1,
    /// ["channel", "UC…"] / ["c", "name"] / ["user", "name"] → 2.
    static func channelBaseLength(_ segments: [String]) -> Int? {
        guard let first = segments.first else { return nil }
        if first.hasPrefix("@"), first.count > 1 { return 1 }
        if ["channel", "c", "user"].contains(first.lowercased()), segments.count >= 2 { return 2 }
        return nil
    }

    static func isVideoID(_ id: String) -> Bool {
        id.count == 11 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }
}

extension String {
    func count(of character: Character) -> Int { reduce(0) { $1 == character ? $0 + 1 : $0 } }
}
