import Foundation

/// Music (audio file) or video download.
public enum MediaMode: String, Codable, Sendable, CaseIterable {
    case music, video
}

/// Deterministic Music/Video choice (SPEC §6). The user can always override it.
public enum ModeRules {
    /// Mode implied by the link alone, or nil when undecided.
    public static func mode(for classification: Classification) -> MediaMode? {
        if classification.site.isMusicHost { return .music }
        if classification.kind == .artistReleases { return .music }
        if classification.channelTab == .releases { return .music }
        if classification.listKind == .album || classification.listKind == .likedMusic { return .music }
        return nil
    }

    /// Full rule: link rules, then probe metadata (category "Music", "… - Topic"
    /// channels), then the last mode used for this host, else Video.
    public static func mode(
        for classification: Classification,
        categories: [String]? = nil,
        channel: String? = nil,
        lastModeForHost: MediaMode? = nil
    ) -> MediaMode {
        if let mode = mode(for: classification) { return mode }
        if let categories, categories.contains(where: { $0.caseInsensitiveCompare("Music") == .orderedSame }) {
            return .music
        }
        if let channel, channel.hasSuffix(" - Topic") { return .music }
        return lastModeForHost ?? .video
    }

    /// Key for remembering the last mode per host ("youtube.com", "vimeo.com").
    public static func hostKey(for url: URL) -> String {
        var host = (url.host() ?? "").lowercased()
        if host.hasPrefix("www.") { host.removeFirst(4) }
        if host.hasPrefix("m.") { host.removeFirst(2) }
        return host
    }
}
