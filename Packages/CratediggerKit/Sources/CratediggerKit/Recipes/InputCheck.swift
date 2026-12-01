import Foundation

/// Checks for what people type into Settings, so a typo can't break every download
/// (yt-dlp stops with a usage error before it even looks at the link).
public enum InputCheck {
    /// yt-dlp's spelling ("2M", "500K"); "2 MB/s" and "2,5M" are understood too.
    /// nil: not a speed, or one nobody means (a bare "2" is 2 bytes per second).
    public static func rateLimit(_ text: String) -> String? {
        let typed = text.filter { !$0.isWhitespace }
        // "1,500K" may be 1500 or 1.5, and "2Mbps" are bits: better ask than guess.
        guard !typed.contains(/[.,]\d{3}(?!\d)/), !typed.contains(/bps$|[KMG]i?b/) else { return nil }
        let compact = typed.replacingOccurrences(of: ",", with: ".")
        guard let match = compact.wholeMatch(of: /(?i)(\d+(?:\.\d+)?)([kmg]?)(?:i?b)?(?:\/s|ps)?/), let value = Double(match.1) else { return nil }
        let unit = match.2.uppercased()
        let factor: Double = switch unit {
        case "K": 1024
        case "M": 1_048_576
        case "G": 1_073_741_824
        default: 1
        }
        return value * factor >= 1024 ? "\(match.1)\(unit)" : nil
    }

    /// nil: not a proxy address. Without a scheme it is an HTTP proxy, as in yt-dlp.
    public static func proxy(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard text.wholeMatch(of: /(?i)(?:(?:https?|socks4a?|socks5h?|socks):\/\/)?[^\s\/]+\/?/) != nil else { return nil }
        let address = text.contains("://") ? text : "http://" + text
        // An IPv6 address stands in brackets.
        guard let host = URL(string: address)?.host(), !host.isEmpty, !host.contains(":") || text.contains("[") else { return nil }
        return address
    }

    /// What is wrong with a file name template, or nil.
    public static func templateProblem(_ text: String) -> String? {
        guard !text.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        var fields = 0
        var rest = Substring(text)
        while let percent = rest.firstIndex(of: "%") {
            rest = rest[percent...].dropFirst()
            if rest.hasPrefix("%") {
                rest = rest.dropFirst()
                continue
            }
            guard rest.hasPrefix("("), let close = rest.firstIndex(of: ")") else {
                return localized("A % must start a field such as \("%(title)s"), or be written %%.")
            }
            let after = rest[close...].dropFirst()
            guard let conversion = after.prefixMatch(of: /[#0\-+ ]*\d*(?:\.\d+)?[diouxXeEfFgGcrsaBjhlqUDS]/) else {
                return localized("A letter is missing after \("%" + rest[...close]): write it like \("%(title)s").")
            }
            fields += 1
            rest = after[conversion.range.upperBound...]
        }
        return fields == 0 ? localized("Use at least one field, such as \("%(title)s"), or every file gets the same name.") : nil
    }
}
