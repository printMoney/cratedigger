import Foundation

/// Turns `FilterOptions` into yt-dlp `--match-filters` expressions.
/// Conditions are AND-ed with "&"; several `--match-filters` options are OR-ed.
public enum MatchFilters {
    /// What passes: the conditions and, if items were picked, only those. A list of lists
    /// (Releases tab) needs two expressions: the albums themselves pass by the first one, their
    /// tracks by the second (verified with yt-dlp 2026.11.23; a track never matches an album's
    /// ID). Picks are IDs, or links where a list gives no IDs (Bandcamp discographies).
    public static func expressions(for filters: FilterOptions, listOfLists: Bool) -> [String] {
        var rest = filters
        rest.selectedIDs = nil
        let conditions = expression(for: rest)
        guard let picks = filters.selectedIDs else {
            guard let conditions else { return [] }
            return listOfLists ? ["!formats", conditions] : [conditions]
        }
        let links = picks.filter { $0.contains("://") }, ids = picks.filter { !$0.contains("://") }
        func anyOf(_ values: [String], _ field: String) -> [String] {
            values.isEmpty ? [] : ["\(field)~=" + quoted("^(\(values.map(regexEscape).joined(separator: "|")))$")]
        }
        func tracks(_ picked: [String]) -> [String] { picked.map { [conditions, $0].compactMap { $0 }.joined(separator: "&") } }
        guard !picks.isEmpty else { return ["id~='^()$'"] }
        if listOfLists {
            return anyOf(ids, "id") + anyOf(links, "url") + tracks(anyOf(ids, "playlist_id") + anyOf(links, "playlist_webpage_url"))
        }
        return tracks(anyOf(ids, "id") + anyOf(links, "original_url"))
    }

    /// Dates, lengths and titles.
    static func expression(for filters: FilterOptions) -> String? {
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
