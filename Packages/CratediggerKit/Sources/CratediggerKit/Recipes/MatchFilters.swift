import Foundation

/// Turns `FilterOptions` into one yt-dlp `--match-filters` expression.
/// Conditions are AND-ed with "&" (several `--match-filters` options would be OR-ed).
public enum MatchFilters {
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
