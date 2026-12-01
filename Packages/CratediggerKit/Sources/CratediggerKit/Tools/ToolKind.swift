import Foundation

/// The helper tools Cratedigger installs (SPEC §12).
public enum ToolKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case ytDlp = "yt-dlp"
    case ffmpeg
    case ffprobe
    case deno

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ytDlp: "yt-dlp"
        case .ffmpeg: "FFmpeg"
        case .ffprobe: "FFprobe"
        case .deno: "Deno"
        }
    }

    /// One plain line for onboarding and Settings.
    public var purpose: String {
        switch self {
        case .ytDlp: localized("Downloads from YouTube, Bandcamp and more.")
        case .ffmpeg: localized("Converts audio, adds covers and tags.")
        case .ffprobe: localized("Reads what is inside downloaded files.")
        case .deno: localized("Solves YouTube's playback challenges.")
        }
    }

    /// Where the tool lives inside the tools folder. yt-dlp is the unpacked zip build
    /// (`yt-dlp_macos` + `_internal/`), which starts ~24× faster than the one-file build.
    public func installLocation(in tools: URL) -> URL {
        switch self {
        case .ytDlp: tools.appending(path: "yt-dlp", directoryHint: .isDirectory)
        case .ffmpeg, .ffprobe, .deno: tools.appending(path: rawValue)
        }
    }

    public func executable(in tools: URL) -> URL {
        switch self {
        case .ytDlp: installLocation(in: tools).appending(path: "yt-dlp_macos")
        case .ffmpeg, .ffprobe, .deno: installLocation(in: tools)
        }
    }

    /// Name of the executable inside the downloaded zip.
    var executableNameInArchive: String {
        self == .ytDlp ? "yt-dlp_macos" : rawValue
    }

    public var versionArguments: [String] {
        switch self {
        case .ytDlp, .deno: ["--version"]
        case .ffmpeg, .ffprobe: ["-version"]
        }
    }

    /// Version from the tool's own output:
    /// "2026.10.26", "ffmpeg version 9.1-https://www.martin-riedl.de Copyright …",
    /// "deno 2.9.8 (stable, release, aarch64-apple-darwin)".
    public func version(fromOutput output: String) -> String? {
        let firstLine = output.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        guard !firstLine.isEmpty else { return nil }
        switch self {
        case .ytDlp:
            return firstLine.split(separator: " ").first.map(String.init)
        case .ffmpeg, .ffprobe:
            let words = firstLine.split(separator: " ").map(String.init)
            guard let index = words.firstIndex(of: "version"), index + 1 < words.count else { return nil }
            let raw = words[index + 1]
            // Builds append their origin: "9.1-https://…", "9.0.2-tessus".
            if let dash = raw.range(of: "-http") ?? raw.range(of: "-www") { return String(raw[..<dash.lowerBound]) }
            return raw
        case .deno:
            let words = firstLine.split(separator: " ")
            guard words.first == "deno", words.count >= 2 else { return nil }
            return String(words[1])
        }
    }
}

/// Which copy of the tools the app uses.
public enum ToolLocation: String, Codable, Sendable, CaseIterable {
    /// Downloaded by the app into Application Support (default).
    case managed
    /// `/opt/homebrew/bin` (Settings ▸ Tools ▸ "Use Homebrew tools").
    case homebrew
}

/// yt-dlp release channel.
public enum UpdateChannel: String, Codable, Sendable, CaseIterable {
    case stable
    case nightly

    public var displayName: String {
        switch self {
        case .stable: localized("Stable")
        case .nightly: localized("Nightly")
        }
    }
}

extension ToolPaths {
    /// The app's own tools folder.
    public static func managed(in tools: URL) -> ToolPaths {
        ToolPaths(ytDlp: ToolKind.ytDlp.executable(in: tools).path,
                  ffmpeg: ToolKind.ffmpeg.executable(in: tools).path,
                  ffprobe: ToolKind.ffprobe.executable(in: tools).path,
                  deno: ToolKind.deno.executable(in: tools).path)
    }

    public static let homebrewFolder = "/opt/homebrew/bin"
    public static let homebrew = ToolPaths.inFolder(homebrewFolder)

    public func path(for kind: ToolKind) -> String {
        switch kind {
        case .ytDlp: ytDlp
        case .ffmpeg: ffmpeg
        case .ffprobe: ffprobe
        case .deno: deno
        }
    }
}
