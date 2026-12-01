import Foundation

/// Numbering after resolving `.automatic` against the link kind.
public enum EffectiveNumbering: Equatable, Sendable {
    case none, playlistOrder, chronological, uploadDate
    /// Subscription jobs: a literal, stable number (e.g. 215 → "0215").
    case explicit(Int)

    public static func resolve(_ numbering: Numbering, kind: LinkKind, itemCount: Int?, explicitNumber: Int?) -> EffectiveNumbering {
        if let explicitNumber { return .explicit(explicitNumber) }
        switch numbering {
        case .none: return .none
        case .playlistOrder: return .playlistOrder
        case .chronological: return .chronological
        case .uploadDate: return .uploadDate
        case .automatic:
            switch kind {
            case .channel: return .chronological
            case .playlist, .album, .artistReleases: return .playlistOrder
            case .unknown: return (itemCount ?? 1) > 1 ? .playlistOrder : .none
            case .single, .search: return .none
            }
        }
    }

    /// yt-dlp expression for the item's number, or nil.
    public var numberExpression: String? {
        switch self {
        case .playlistOrder: "playlist_index"
        case .chronological: "n_entries+1-playlist_index"
        case .none, .uploadDate, .explicit: nil
        }
    }
}

/// `-o` templates (SPEC §7). Filenames only: the app decides folders and passes `-P`.
public enum FilenameTemplates {
    public static let title = "%(title).150B"
    /// After "File name too long": 1 bounds artist and title, 2 leaves the artist out (disks
    /// that count bytes, not letters).
    static func shorterName(_ level: Int, fields: [String]) -> String {
        (level > 1 ? "" : "%(\(fields.map { $0 + ".:60" }.joined(separator: ","))&{} - |)s") + "%(title).100B"
    }
    public static let artistPrefix = "%(artist&{} - |)s"
    public static let datePrefix = "%(upload_date>%Y-%m-%d)s - "
    public static let idSuffix = " [%(id)s]"
    public static let extensionPart = ".%(ext)s"

    /// Subscription jobs download one video, where playlist numbers are "NA": put the
    /// literal number in place of the custom template's numbering fields, or in front.
    static func withLiteralNumber(_ template: String, _ literal: String) -> String {
        let pattern = #"%\([^)]*(?:playlist_index|playlist_autonumber|autonumber)[^)]*\)[#0\-+ ]*\d*(?:\.\d+)?[diouxXs]"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return literal + " - " + template }
        let range = NSRange(template.startIndex..., in: template)
        guard regex.firstMatch(in: template, range: range) != nil else { return literal + " - " + template }
        return regex.stringByReplacingMatches(in: template, range: range, withTemplate: NSRegularExpression.escapedTemplate(for: literal))
    }

    /// A name used as it is (no fields, no folders).
    public static func literal(_ name: String) -> String {
        name.replacingOccurrences(of: "%", with: "%%").replacingOccurrences(of: "/", with: "⧸") + extensionPart
    }

    /// Digits for numbers: from the probe's item count, minimum 2.
    public static func digits(forCount count: Int?) -> Int {
        max(2, String(max(count ?? 0, 1)).count)
    }

    public static func template(
        numbering: EffectiveNumbering,
        digits: Int,
        kind: LinkKind,
        options: DownloadOptions,
        shorter: Int = 0
    ) -> String {
        if shorter == 0, let custom = options.customTemplate?.trimmingCharacters(in: .whitespacesAndNewlines), !custom.isEmpty,
           InputCheck.templateProblem(custom) == nil {
            var safe = custom.replacingOccurrences(of: "/", with: "⧸")
            if case .explicit(let number) = numbering {
                safe = withLiteralNumber(safe, String(format: "%0\(digits)d", number))
            }
            return safe.hasSuffix(extensionPart) ? safe : safe + extensionPart
        }
        var prefix = ""
        switch numbering {
        case .playlistOrder, .chronological:
            prefix = "%(\(numbering.numberExpression!))0\(digits)d - "
        case .explicit(let number):
            prefix = String(format: "%0\(digits)d", number) + " - "
        case .uploadDate:
            prefix = datePrefix
        case .none:
            break
        }
        if options.datePrefix, numbering != .uploadDate { prefix += datePrefix }
        let name: String
        if numbering == .none && !kind.isCollection {
            // SPEC §7 writes "%(artist,uploader)s - ", which names files "NA - Title" when a
            // site has neither field (verified); the replacement form drops the prefix instead.
            name = shorter > 0 ? shorterName(shorter, fields: ["artist", "uploader"]) : "%(artist,uploader&{} - |)s" + title
        } else {
            name = shorter > 0 ? shorterName(shorter, fields: ["artist"]) : artistPrefix + title
        }
        let suffix = options.appendID ? idSuffix : ""
        let file = prefix + name + suffix + extensionPart
        // Albums of an artist: one sub-folder per album (the only folder part we allow).
        return kind == .artistReleases ? "%(playlist_title)s/" + file : file
    }
}

/// Folder names chosen by the app (`-P`), sanitised for macOS and yt-dlp.
public enum FolderNaming {
    static let tabSuffixes = [" - Videos", " - Releases", " - Shorts", " - Live", " - Playlists", " - Podcasts", " - Home"]

    /// Safe single path component: no "/" or ":", no leading dot, no "$" (yt-dlp
    /// expands environment variables in paths), at most 120 UTF-8 bytes.
    public static func sanitize(_ name: String) -> String {
        var text = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
            .map(String.init).joined()
        text = text.replacingOccurrences(of: "/", with: "⧸")
            .replacingOccurrences(of: ":", with: "：")
            .replacingOccurrences(of: "$", with: "＄")
            .replacingOccurrences(of: "\\", with: "⧹")
        text = text.trimmingCharacters(in: .whitespaces)
        while text.hasPrefix(".") { text.removeFirst() }
        while text.hasSuffix(".") || text.hasSuffix(" ") { text.removeLast() }
        while text.utf8.count > 120 { text.removeLast() }
        text = text.trimmingCharacters(in: .whitespaces)
        return text.isEmpty ? "Untitled" : text
    }

    /// "Discos Viajantes - Videos" → "Discos Viajantes"; "… - Topic" → "…".
    public static func stripTabSuffix(_ title: String) -> String {
        var text = title
        for suffix in tabSuffixes + [" - Topic"] where text.hasSuffix(suffix) {
            text.removeLast(suffix.count)
        }
        return text
    }

    /// Destination: singles go straight into the base folder; collections get a sub-folder.
    public static func destination(base: URL, kind: LinkKind, collectionName: String?) -> URL {
        guard kind.isCollection, let collectionName, !collectionName.isEmpty else { return base }
        return base.appending(path: sanitize(stripTabSuffix(collectionName)), directoryHint: .isDirectory)
    }
}
