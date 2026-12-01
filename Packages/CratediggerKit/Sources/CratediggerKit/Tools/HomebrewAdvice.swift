import Foundation

/// What choosing the Homebrew tools means: Cratedigger doesn't update those, and YouTube
/// regularly breaks older yt-dlp versions.
public enum HomebrewAdvice {
    /// yt-dlp versions are dates ("2026.10.26", nightly "2026.10.26.232845").
    public static func isOlder(_ version: String?, than latest: String?) -> Bool {
        guard let version, let latest else { return false }
        func parts(_ text: String) -> [Int]? {
            let numbers = text.split(separator: ".").map { Int($0) }
            return numbers.contains(nil) || numbers.count < 3 ? nil : numbers.compactMap { $0 }
        }
        guard let old = parts(version), let new = parts(latest) else { return false }
        return old.lexicographicallyPrecedes(new)
    }

    public static func message(installed: String?, latest: String?) -> String {
        var text = localized("Cratedigger then uses yt-dlp, FFmpeg and Deno from Homebrew and doesn't update them.")
        if isOlder(installed, than: latest), let installed, let latest {
            text += " " + localized("Homebrew's yt-dlp (\(installed)) is older than the newest one (\(latest)), so YouTube may not work until you run “brew upgrade yt-dlp” in Terminal.")
        }
        return text
    }
}
