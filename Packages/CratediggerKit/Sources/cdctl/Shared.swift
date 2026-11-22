import CratediggerKit
import Foundation

func fail(_ message: String, code: Int32 = 1) -> Never {
    FileHandle.standardError.write(Data((message + "\n").utf8))
    exit(code)
}

func megabytes(_ bytes: Int64) -> String {
    String(format: "%.1f MB", Double(bytes) / 1_000_000)
}

/// Absolute path of this cdctl binary: it doubles as yt-dlp's cover hook (`cdctl --cover`).
var cdctlPath: String {
    let raw = CommandLine.arguments[0]
    if raw.hasPrefix("/") { return raw }
    if raw.contains("/") { return URL(filePath: raw, relativeTo: URL(filePath: FileManager.default.currentDirectoryPath)).standardizedFileURL.path }
    let path = ProcessInfo.processInfo.environment["PATH"] ?? ""
    for folder in path.split(separator: ":") {
        let candidate = "\(folder)/\(raw)"
        if FileManager.default.isExecutableFile(atPath: candidate) { return candidate }
    }
    return raw
}

/// `--name value` options and plain words.
struct ParsedArguments {
    var words: [String] = []
    var options: [String: String] = [:]
    var flags: Set<String> = []

    init(_ arguments: [String], valued: Set<String>) {
        var index = 0
        while index < arguments.count {
            let argument = arguments[index]
            if argument.hasPrefix("--"), valued.contains(argument), index + 1 < arguments.count {
                options[argument] = arguments[index + 1]
                index += 2
            } else if argument.hasPrefix("--") {
                flags.insert(argument)
                index += 1
            } else {
                words.append(argument)
                index += 1
            }
        }
    }
}

/// Preset names on the command line.
func parseFormat(_ name: String?) -> (OutputFormat, LosslessCodec?)? {
    switch name?.lowercased() {
    case nil: nil
    case "m4a": (.m4a, nil)
    case "original", "opus": (.originalAudio, nil)
    case "mp3": (.mp3, nil)
    case "alac", "lossless": (.lossless, .alac)
    case "flac": (.lossless, .flac)
    case "mp4": (.mp4, nil)
    case "mkv", "original-video": (.originalVideo, nil)
    default: nil
    }
}

/// Prints tool install progress, at most one line per 10 % per tool.
final class ToolProgressPrinter: @unchecked Sendable {
    private let lock = NSLock()
    private var lastStep: [ToolKind: Int] = [:]

    func handle(_ event: ToolInstallEvent) {
        lock.withLock {
            switch event {
            case let .resolving(kind): print("\(kind.displayName): looking up the latest version")
            case let .downloading(kind, received, expected):
                guard let expected, expected > 0 else { return }
                let step = Int(Double(received) / Double(expected) * 10)
                guard step != lastStep[kind] else { return }
                lastStep[kind] = step
                print("\(kind.displayName): downloading \(step * 10)% of \(megabytes(expected))")
            case let .verifying(kind): print("\(kind.displayName): checking SHA-256")
            case let .installing(kind): print("\(kind.displayName): unpacking and test-running")
            case let .installed(kind, version): print("\(kind.displayName): installed \(version)")
            case let .failed(kind, message): print("\(kind.displayName): FAILED – \(message)")
            }
        }
    }
}
