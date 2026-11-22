import Foundation

/// A metadata value as yt-dlp's template engine sees it.
public enum TemplateValue: Sendable, Hashable {
    case string(String)
    case int(Int)
    case double(Double)

    var number: Double? {
        switch self {
        case let .int(value): Double(value)
        case let .double(value): value
        case let .string(text): Double(text.trimmingCharacters(in: .whitespaces))
        }
    }

    /// Python's `str()` of the value.
    var text: String {
        switch self {
        case let .string(text): text
        case let .int(value): String(value)
        case let .double(value): value.rounded() == value && abs(value) < 1e16 ? String(format: "%.1f", value) : String(value)
        }
    }
}

/// Renders an output template the way yt-dlp names files, for the live filename
/// preview (SPEC §7). Covers what Cratedigger's templates and typical custom
/// templates use: fields, alternatives `a,b`, arithmetic `a+1-b`, dates `>%Y-%m-%d`,
/// `&replacement`, `|default`, flags/width/precision, `.NB` byte truncation, `%%`,
/// and yt-dlp's filename sanitising. Checked against yt-dlp 2026.10.26 output.
public enum TemplatePreview {
    public static let placeholder = "NA"
    /// Widths and precisions above this are ignored: file names can't be longer anyway,
    /// and the preview runs on every keystroke.
    static let maximumWidth = 255

    public static func render(_ template: String, fields: [String: TemplateValue]) -> String {
        var output = ""
        var index = template.startIndex
        while index < template.endIndex {
            let character = template[index]
            guard character == "%" else {
                output.append(character)
                index = template.index(after: index)
                continue
            }
            let next = template.index(after: index)
            if next < template.endIndex, template[next] == "%" {
                output.append("%")
                index = template.index(after: next)
                continue
            }
            if next < template.endIndex, template[next] == "(",
               let close = template[next...].firstIndex(of: ")"),
               let (format, end) = formatSpec(in: template, from: template.index(after: close)) {
                let key = String(template[template.index(after: next)..<close])
                output += evaluate(key: key, format: format, fields: fields)
                index = end
                continue
            }
            output.append(character)
            index = next
        }
        return output
    }

    // MARK: - Format spec

    struct FormatSpec: Equatable {
        var flags = ""
        var width: Int?
        var precision: Int?
        var conversion: Character = "s"
    }

    static let conversions = Set("diouxXeEfFgGcrsaljhqBUDS")

    /// Parses `[flags][width][.precision][hlL]conversion` after a `%(key)`.
    static func formatSpec(in template: String, from start: String.Index) -> (FormatSpec, String.Index)? {
        var spec = FormatSpec()
        var index = start
        func peek() -> Character? { index < template.endIndex ? template[index] : nil }
        while let c = peek(), "#0-+ ".contains(c) { spec.flags.append(c); index = template.index(after: index) }
        var digits = ""
        while let c = peek(), c.isASCII, c.isNumber { digits.append(c); index = template.index(after: index) }
        spec.width = Int(digits).map { min($0, maximumWidth) } ?? (digits.isEmpty ? nil : maximumWidth)
        if peek() == "." {
            index = template.index(after: index)
            var precision = ""
            while let c = peek(), c.isASCII, c.isNumber { precision.append(c); index = template.index(after: index) }
            spec.precision = Int(precision).map { min($0, maximumWidth) } ?? (precision.isEmpty ? 0 : maximumWidth)
        }
        if let c = peek(), "hlL".contains(c), template.index(after: index) < template.endIndex,
           conversions.contains(template[template.index(after: index)]) {
            index = template.index(after: index)
        }
        guard let conversion = peek(), conversions.contains(conversion) else { return nil }
        spec.conversion = conversion
        return (spec, template.index(after: index))
    }

    // MARK: - Key evaluation

    struct Key {
        var field: String
        var strftime: String?
        var alternate: String?
        var replacement: String?
        var defaultValue: String?
    }

    /// `field[>strf][,alternates][&replacement][|default]`, mirroring yt-dlp's INTERNAL_FORMAT_RE.
    static func parseKey(_ key: String) -> Key {
        var rest = Substring(key)
        var parsed = Key(field: "")
        if let bar = rest.firstIndex(of: "|") {
            parsed.defaultValue = String(rest[rest.index(after: bar)...])
            rest = rest[..<bar]
        }
        if let amp = rest.firstIndex(of: "&") {
            parsed.replacement = String(rest[rest.index(after: amp)...])
            rest = rest[..<amp]
        }
        if let gt = rest.firstIndex(of: ">") {
            // The date format runs to the first unescaped comma (start of the alternates).
            let afterGT = rest[rest.index(after: gt)...]
            if let comma = afterGT.firstIndex(of: ",") {
                parsed.strftime = String(afterGT[..<comma])
                parsed.alternate = String(afterGT[afterGT.index(after: comma)...])
            } else {
                parsed.strftime = String(afterGT)
            }
            parsed.field = String(rest[..<gt])
        } else if let comma = rest.firstIndex(of: ",") {
            parsed.field = String(rest[..<comma])
            parsed.alternate = String(rest[rest.index(after: comma)...])
        } else {
            parsed.field = String(rest)
        }
        return parsed
    }

    static func evaluate(key rawKey: String, format: FormatSpec, fields: [String: TemplateValue]) -> String {
        var key = parseKey(rawKey)
        var value = lookup(key, fields: fields)
        // Alternatives carry the replacement and default with them ("a,b&{} - |").
        while value == nil, let alternate = key.alternate {
            var next = parseKey(alternate)
            if next.replacement == nil { next.replacement = key.replacement }
            if next.defaultValue == nil { next.defaultValue = key.defaultValue }
            key = next
            value = lookup(key, fields: fields)
        }
        if let current = value, let replacement = key.replacement {
            value = .string(replacement.replacingOccurrences(of: "{}", with: current.text))
        }

        var format = format
        // yt-dlp pads %(playlist_index)s to the playlist's digit count.
        if format.conversion == "s", key.field == "playlist_index", case .int = value,
           let count = fields["n_entries"]?.number, count.isFinite, count >= 1 {
            format = FormatSpec(flags: "0", width: min(integerText(count).count, maximumWidth), precision: nil, conversion: "d")
        }
        // Missing values print the default as plain text: yt-dlp drops width and flags.
        let fallback = sanitize(key.defaultValue ?? placeholder)
        guard let value else { return fallback }
        switch format.conversion {
        case "d", "i", "u":
            guard let number = value.number, number.isFinite else { return fallback }
            return pad(signed(integerText(number), format), format, numeric: true)
        case "f", "F", "e", "E", "g", "G":
            guard let number = value.number, number.isFinite else { return fallback }
            return pad(signed(String(format: "%.\(format.precision ?? 6)f", number), format), format, numeric: true)
        case "B":
            return sanitize(pad(truncate(value.text, bytes: format.precision), format))
        default:
            var text = value.text
            if let precision = format.precision { text = String(text.prefix(precision)) }
            return sanitize(pad(text, format))
        }
    }

    static func lookup(_ key: Key, fields: [String: TemplateValue]) -> TemplateValue? {
        guard var value = arithmetic(key.field, fields: fields) else { return nil }
        if let strftime = key.strftime {
            guard let date = date(from: value) else { return nil }
            value = .string(format(date, strftime))
        }
        return value
    }

    /// `n_entries+1-playlist_index`: fields and integers joined by + and -.
    static func arithmetic(_ expression: String, fields: [String: TemplateValue]) -> TemplateValue? {
        let trimmed = expression.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty else { return nil }
        var terms: [(sign: Double, token: String)] = []
        var token = ""
        var sign = 1.0
        for character in trimmed {
            if (character == "+" || character == "-") && !token.isEmpty {
                terms.append((sign, token))
                token = ""
                sign = character == "+" ? 1 : -1
            } else {
                token.append(character)
            }
        }
        terms.append((sign, token))
        if terms.count == 1 {
            return fields[trimmed]
        }
        var total = 0.0
        var allIntegers = true
        for (sign, token) in terms {
            let number: Double
            if let literal = Double(token) {
                number = literal
            } else if let field = fields[token], let value = field.number {
                if case .double = field { allIntegers = false }
                number = value
            } else {
                return nil
            }
            total += sign * number
        }
        guard total.isFinite else { return nil }
        if allIntegers, total.rounded() == total, let exact = Int(exactly: total) { return .int(exact) }
        return .double(total)
    }

    /// Python's int() of a float, without trapping on huge values.
    static func integerText(_ number: Double) -> String {
        let truncated = number.rounded(.towardZero)
        if let exact = Int(exactly: truncated) { return String(exact) }
        return String(format: "%.0f", truncated)
    }

    // MARK: - Dates

    static func date(from value: TemplateValue) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        if case let .string(text) = value, text.count == 8, let number = Int(text) {
            return calendar.date(from: DateComponents(year: number / 10000, month: number / 100 % 100, day: number % 100))
        }
        // Timestamps only within ±3,000 years; anything else is not a date.
        if let seconds = value.number, abs(seconds) < 9.5e10 { return Date(timeIntervalSince1970: seconds) }
        return nil
    }

    static func format(_ date: Date, _ strftime: String) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        var output = ""
        var escaped = false
        for character in strftime {
            if escaped {
                switch character {
                case "Y": output += String(format: "%04d", parts.year ?? 0)
                case "y": output += String(format: "%02d", (parts.year ?? 0) % 100)
                case "m": output += String(format: "%02d", parts.month ?? 0)
                case "d": output += String(format: "%02d", parts.day ?? 0)
                case "H": output += String(format: "%02d", parts.hour ?? 0)
                case "M": output += String(format: "%02d", parts.minute ?? 0)
                case "S": output += String(format: "%02d", parts.second ?? 0)
                case "%": output += "%"
                default: output += "%" + String(character)
                }
                escaped = false
            } else if character == "%" {
                escaped = true
            } else {
                output.append(character)
            }
        }
        return output
    }

    // MARK: - Formatting helpers

    static func pad(_ text: String, _ format: FormatSpec, numeric: Bool = false) -> String {
        guard let width = format.width, text.count < width else { return text }
        let fill = String(repeating: numeric && format.flags.contains("0") && !format.flags.contains("-") ? "0" : " ", count: width - text.count)
        if format.flags.contains("-") { return text + fill }
        if numeric, format.flags.contains("0"), let sign = text.first, "+- ".contains(sign) {
            return String(sign) + fill + text.dropFirst()
        }
        return fill + text
    }

    /// The `+` and space flags of numeric conversions.
    static func signed(_ text: String, _ format: FormatSpec) -> String {
        guard !text.hasPrefix("-") else { return text }
        if format.flags.contains("+") { return "+" + text }
        if format.flags.contains(" ") { return " " + text }
        return text
    }

    /// `.NB`: at most N bytes of UTF-8, never splitting a character.
    static func truncate(_ text: String, bytes limit: Int?) -> String {
        guard let limit, text.utf8.count > limit else { return text }
        var result = ""
        var used = 0
        for scalar in text.unicodeScalars {
            let size = String(scalar).utf8.count
            guard used + size <= limit else { break }
            result.unicodeScalars.append(scalar)
            used += size
        }
        return result
    }

    /// yt-dlp's `sanitize_filename` in its default (non-restricted) mode.
    public static func sanitize(_ value: String) -> String {
        guard !value.isEmpty else { return "" }
        // "12:30" timestamps become "12_30".
        var text = value
        if let regex = try? NSRegularExpression(pattern: "[0-9]+(?::[0-9]+)+") {
            let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).reversed()
            for match in matches {
                guard let range = Range(match.range, in: text) else { continue }
                text.replaceSubrange(range, with: text[range].replacingOccurrences(of: ":", with: "_"))
            }
        }
        var result = ""
        for scalar in text.unicodeScalars {
            switch scalar {
            case "\n": result += " "
            case "/": result += "\u{29F8}"
            case "\\": result += "\u{29F9}"
            case "\"", "*", ":", "<", ">", "?", "|":
                result.unicodeScalars.append(Unicode.Scalar(scalar.value + 0xFEE0)!)
            case _ where scalar.value < 32 || scalar.value == 127:
                continue
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result.isEmpty ? "_" : result
    }

    // MARK: - Preview data

    /// Applies the same title rules the download uses (tidy junk, "Artist – Title"
    /// split), so the preview of a raw probed item matches the final file name.
    public static func applyingTagRules(to fields: [String: TemplateValue], options: DownloadOptions) -> [String: TemplateValue] {
        var fields = fields
        guard case var .string(title)? = fields["title"] else { return fields }
        if options.tidyTitles, let tidy = try? NSRegularExpression(pattern: ArgumentBuilder.tidyTitlePattern) {
            title = tidy.stringByReplacingMatches(in: title, range: NSRange(title.startIndex..., in: title), withTemplate: "")
        }
        if let split = try? NSRegularExpression(pattern: #"^(.+?)\s+[-–—]\s+(.+)$"#, options: [.dotMatchesLineSeparators]),
           let match = split.firstMatch(in: title, range: NSRange(title.startIndex..., in: title)),
           let artist = Range(match.range(at: 1), in: title), let rest = Range(match.range(at: 2), in: title) {
            fields["artist"] = .string(String(title[artist]))
            title = String(title[rest])
        }
        fields["title"] = .string(title)
        return fields
    }

    /// Example metadata shown before a real item has been probed.
    public static func sampleFields(for kind: LinkKind, ext: String) -> [String: TemplateValue] {
        var fields: [String: TemplateValue] = [
            "id": .string("BHcfpV8vUZU"),
            "title": .string("Noche de Luna (1974)"),
            "artist": .string("Grupo Raro"),
            "uploader": .string("Discos Viajantes"),
            "channel": .string("Discos Viajantes"),
            "upload_date": .string("20190412"),
            "duration": .int(213),
            "ext": .string(ext),
        ]
        switch kind {
        case .playlist, .album, .artistReleases:
            fields["playlist_title"] = .string("Joyas Tropicales")
            fields["playlist_index"] = .int(7)
            fields["n_entries"] = .int(12)
        case .channel:
            fields["playlist_title"] = .string("Discos Viajantes - Videos")
            fields["playlist_index"] = .int(89)
            fields["n_entries"] = .int(214)
        case .single, .search, .unknown:
            break
        }
        return fields
    }
}
