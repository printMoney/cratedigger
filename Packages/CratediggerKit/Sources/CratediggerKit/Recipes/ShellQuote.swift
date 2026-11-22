import Foundation

/// POSIX-shell quoting for "Copy command" and shell-style splitting for the
/// "Extra yt-dlp arguments" field. Nothing here ever runs a shell.
public enum ShellQuote {
    public enum SplitError: Error, Equatable, Sendable {
        case unterminatedQuote
        case danglingEscape
    }

    static let safeCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-+=/.,:@%")

    /// Quotes one argument so a POSIX shell (and zsh) reads it back unchanged.
    public static func quote(_ argument: String) -> String {
        // A leading "=" triggers zsh's command-path expansion, so quote it too.
        if !argument.isEmpty, !argument.hasPrefix("="),
           argument.unicodeScalars.allSatisfy({ safeCharacters.contains($0) }) {
            return argument
        }
        return "'" + argument.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A full command line, e.g. for the clipboard.
    public static func commandLine(_ argv: [String]) -> String {
        argv.map(quote).joined(separator: " ")
    }

    /// Splits text like a POSIX shell would (quotes, backslashes), without expansions.
    public static func split(_ text: String) throws(SplitError) -> [String] {
        var result: [String] = []
        var current = ""
        var inToken = false
        var iterator = Array(text).makeIterator()

        enum State { case plain, single, double }
        var state = State.plain

        while let ch = iterator.next() {
            switch state {
            case .plain:
                if ch.isWhitespace {
                    if inToken { result.append(current); current = ""; inToken = false }
                } else if ch == "'" {
                    state = .single; inToken = true
                } else if ch == "\"" {
                    state = .double; inToken = true
                } else if ch == "\\" {
                    guard let next = iterator.next() else { throw .danglingEscape }
                    if next != "\n" { current.append(next) }
                    inToken = true
                } else {
                    current.append(ch); inToken = true
                }
            case .single:
                if ch == "'" { state = .plain } else { current.append(ch) }
            case .double:
                if ch == "\"" {
                    state = .plain
                } else if ch == "\\" {
                    guard let next = iterator.next() else { throw .unterminatedQuote }
                    if ["\"", "\\", "$", "`"].contains(next) {
                        current.append(next)
                    } else if next != "\n" {
                        current.append("\\"); current.append(next)
                    }
                } else {
                    current.append(ch)
                }
            }
        }
        guard state == .plain else { throw .unterminatedQuote }
        if inToken { result.append(current) }
        return result
    }

    /// Options in extra arguments that run commands (shown as a warning in the UI).
    public static func runsCommands(_ arguments: [String]) -> Bool {
        arguments.contains { $0 == "--exec" || $0.hasPrefix("--exec=") || $0 == "--exec-before-download" || $0.hasPrefix("--netrc-cmd") }
    }
}
