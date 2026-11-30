import Foundation

/// Turns `FilterOptions` into yt-dlp `--match-filters` expressions.
/// Conditions are AND-ed with "&"; several `--match-filters` options are OR-ed.
public enum MatchFilters {
    /// One expression, or two for a list of lists (Releases tab): the albums themselves pass
    /// by the first one, their tracks by the second (verified with yt-dlp 2026.11.23; a track
    /// never matches an album's ID).
    public static func expressions(for filters: FilterOptions, listOfLists: Bool) -> [String] {
        guard listOfLists else { return expression(for: filters).map { [$0] } ?? [] }
        var tracks = filters
        tracks.selectedIDs = nil
        let conditions = expression(for: tracks)
        guard let ids = filters.selectedIDs else { return conditions.map { ["!formats", $0] } ?? [] }
        let picked = "^(\(ids.map(regexEscape).joined(separator: "|")))$"
        return ["id~=" + quoted(picked), [conditions, "playlist_id~=" + quoted(picked)].compactMap { $0 }.joined(separator: "&")]
    }

    public static func expression(for filters: FilterOptions) -> String? {
        var parts: [String] = []
        if let date = filters.uploadedOnOrAfter, isDate(date) { parts.append("upload_date>=\(date)") }
        if let date = filters.uploadedOnOrBefore, isDate(date) { parts.append("upload_date<=\(date)") }
        if let seconds = filters.minDuration, seconds > 0 { parts.append("duration>=\(seconds)") }
        if let seconds = filters.maxDuration, seconds > 0 { parts.append("duration<=\(seconds)") }
        if let text = filters.titleContains?.trimmingCharacters(in: .whitespaces), !text.isEmpty {
            parts.append("title~=" + quoted("(?i)" + regexEscape(text)))
        }
        if let text = filters.titleExcludes?.trimmingCharacters(in: .whitespaces), !text.isEmpty {
            parts.append("title!~=" + quoted("(?i)" + regexEscape(text)))
        }
        if let ids = filters.selectedIDs {
            let alternatives = ids.map(regexEscape).joined(separator: "|")
            parts.append("id~=" + quoted("^(\(alternatives))$"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: "&")
    }

    /// One item of a page, and not what an earlier run finished.
    static func items(only: String?, skipping: [String]) -> String? {
        var parts: [String] = []
        if let only { parts.append("id~=" + quoted("^\(regexEscape(only))$")) }
        if !skipping.isEmpty { parts.append("id!~=" + quoted("^(\(skipping.map(regexEscape).joined(separator: "|")))$")) }
        return parts.isEmpty ? nil : parts.joined(separator: "&")
    }

    static func isDate(_ text: String) -> Bool {
        text.count == 8 && text.allSatisfy(\.isNumber)
    }

    /// Escapes Python regex metacharacters.
    static func regexEscape(_ text: String) -> String {
        let special: Set<Character> = ["\\", "^", "$", ".", "|", "?", "*", "+", "(", ")", "[", "]", "{", "}"]
        var result = ""
        for ch in text {
            if special.contains(ch) { result.append("\\") }
            result.append(ch)
        }
        return result
    }

    /// Single-quoted match-filter value: escape quotes, and "&" (yt-dlp splits on it first).
    static func quoted(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "'", with: "\\'")
            .replacingOccurrences(of: "&", with: "\\&")
        return "'\(escaped)'"
    }
}
