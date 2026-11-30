import Foundation

/// What the smart field contains after parsing.
public enum SmartInput: Equatable, Sendable {
    case empty
    /// One or more normalized http(s) links, de-duplicated, in order.
    case links([URL])
    /// Plain text that is not a link: "Search YouTube for …".
    case search(String)
}

/// Finds links in pasted or dropped text, `.webloc`/`.url` files and one-per-line lists.
public enum LinkExtractor {
    public static func parse(_ text: String) -> SmartInput {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        if let query = URLClassifier.searchQuery(fromPrefixed: trimmed) { return .search(query) }
        let found = links(in: trimmed)
        if !found.isEmpty { return .links(found) }
        // A lone malformed link-like token should not become a search.
        if trimmed.contains("://") || (!trimmed.contains(" ") && trimmed.contains("/")) { return .empty }
        return trimmed.count >= 2 ? .search(trimmed) : .empty
    }

    /// All http(s) links in free text, normalized and de-duplicated (first occurrence wins).
    public static func links(in text: String) -> [URL] {
        var candidates: [(Int, String)] = []
        if let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue) {
            let range = NSRange(text.startIndex..<text.endIndex, in: text)
            for match in detector.matches(in: text, options: [], range: range) {
                guard let swiftRange = Range(match.range, in: text) else { continue }
                // Use the literal text (not match.url) so we keep https and the original path.
                candidates.append((match.range.location, String(text[swiftRange])))
            }
        }
        // Whitespace-separated tokens catch forms the detector may skip, but only when they
        // clearly are links: a scheme, "www." or a known media site ("cover.jpg" and
        // "St.Vincent" are words, not links; the detector already knows real domains).
        var offset = 0
        for token in text.split(omittingEmptySubsequences: false, whereSeparator: { $0.isWhitespace }) {
            let word = String(token)
            if word.contains(".") && isLinkWord(word) && !candidates.contains(where: { $0.1.contains(word) || word.contains($0.1) }) {
                candidates.append((offset, word))
            }
            offset += word.utf16.count + 1
        }
        candidates.sort { $0.0 < $1.0 }

        var seen = Set<String>()
        var result: [URL] = []
        for (_, candidate) in candidates {
            guard let url = URLNormalizer.normalize(candidate) else { continue }
            if seen.insert(url.absoluteString).inserted { result.append(url) }
        }
        return result
    }

    static func isLinkWord(_ word: String) -> Bool {
        let lower = word.lowercased()
        if lower.contains("://") || lower.hasPrefix("www.") { return true }
        guard let host = URLNormalizer.normalize(word)?.host()?.lowercased() else { return false }
        return KnownHost.site(for: host) != nil
    }

    /// Files that may hold links. Anything else (music, videos, folders) isn't even opened.
    static let linkFileTypes: Set<String> = ["webloc", "url", "txt", "text", "md", "markdown", "csv", "tsv"]
    static let linkFileLimit = 2_000_000

    /// Links from a dropped file: `.webloc` (plist), `.url` (Internet shortcut) or text.
    public static func links(fromFileAt fileURL: URL) -> [URL] {
        guard linkFileTypes.contains(fileURL.pathExtension.lowercased()),
              let values = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]), values.isRegularFile == true,
              (values.fileSize ?? .max) <= linkFileLimit, let data = try? Data(contentsOf: fileURL) else { return [] }
        switch fileURL.pathExtension.lowercased() {
        case "webloc":
            if let plist = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
               let string = plist["URL"] as? String, let url = URLNormalizer.normalize(string) {
                return [url]
            }
            return []
        case "url":
            let text = String(decoding: data, as: UTF8.self)
            for line in text.split(whereSeparator: \.isNewline) where line.lowercased().hasPrefix("url=") {
                if let url = URLNormalizer.normalize(String(line.dropFirst(4))) { return [url] }
            }
            return []
        default:
            return links(in: String(decoding: data, as: UTF8.self))
        }
    }
}
