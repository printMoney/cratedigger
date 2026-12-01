import Foundation

/// The output recipe (SPEC §7).
public enum OutputFormat: String, Codable, Sendable, CaseIterable {
    /// Best for Apple — M4A (music default): AAC remux, MP3 kept, others → AAC 256k.
    case m4a
    /// Original — best stream: keeps the source codec (YouTube: Opus).
    case originalAudio
    /// MP3 — maximum compatibility (V0 or CBR 320).
    case mp3
    /// Lossless container — ALAC (or FLAC).
    case lossless
    /// Plays on this Mac — MP4 (video default): remux only.
    case mp4
    /// Original — best quality: VP9/AV1 + Opus in MKV.
    case originalVideo

    public var mode: MediaMode {
        switch self {
        case .m4a, .originalAudio, .mp3, .lossless: .music
        case .mp4, .originalVideo: .video
        }
    }

    public var displayName: String {
        switch self {
        case .m4a: localized("Best for Apple — M4A")
        case .originalAudio: localized("Original — best stream")
        case .mp3: localized("MP3 — maximum compatibility")
        case .lossless: localized("Lossless container — ALAC")
        case .mp4: localized("Plays on this Mac — MP4")
        case .originalVideo: localized("Original — best quality")
        }
    }

    /// What the finished file may be called (for "is this name taken?").
    public func finalExtensions(_ options: DownloadOptions = DownloadOptions()) -> [String] {
        switch self {
        case .m4a: ["m4a", "mp3"] // MP3 sources stay MP3
        case .originalAudio: ["opus", "m4a", "mp3", "ogg", "oga", "flac", "wav", "webm", "aac", "mka"]
        case .mp3: ["mp3"]
        case .lossless: options.losslessCodec == .flac ? ["flac"] : ["m4a"]
        case .mp4: ["mp4"]
        case .originalVideo: ["mkv", "webm", "mp4"]
        }
    }

    /// Tells two presets with the same extension apart: "Song (ALAC).m4a".
    public func nameLabel(_ options: DownloadOptions = DownloadOptions()) -> String {
        switch self {
        case .m4a: "AAC"
        case .originalAudio, .originalVideo: "Original"
        case .mp3: "MP3"
        case .lossless: options.losslessCodec == .flac ? "FLAC" : "ALAC"
        case .mp4: "MP4"
        }
    }

    /// The `-f` selector of the audio presets and of "Original" video. The MP4 preset has
    /// no `-f` (it sorts with `-S`); the probe must use `ArgumentBuilder.selectionArguments`.
    public func formatSelector(options: DownloadOptions = DownloadOptions()) -> String {
        switch self {
        case .m4a: "ba[acodec^=mp4a]/ba[acodec^=mp3]/ba/b"
        case .originalAudio, .lossless: "ba/b"
        case .mp3: "ba[acodec^=mp3]/ba/b"
        case .mp4: "bv*+ba/b"
        case .originalVideo: "bv*+ba/b"
        }
    }
}

/// A named, exportable configuration (format + options).
public struct Preset: Codable, Sendable, Hashable, Identifiable {
    public var id: String
    public var name: String
    public var format: OutputFormat
    public var options: DownloadOptions
    public var isBuiltIn: Bool

    public var mode: MediaMode { format.mode }

    public init(id: String, name: String, format: OutputFormat, options: DownloadOptions = DownloadOptions(), isBuiltIn: Bool = false) {
        self.id = id
        self.name = name
        self.format = format
        self.options = options
        self.isBuiltIn = isBuiltIn
    }

    public static let appleM4A = Preset(id: "builtin.m4a", name: OutputFormat.m4a.displayName, format: .m4a, isBuiltIn: true)
    public static let originalAudio = Preset(id: "builtin.original-audio", name: OutputFormat.originalAudio.displayName, format: .originalAudio, isBuiltIn: true)
    public static let mp3 = Preset(id: "builtin.mp3", name: OutputFormat.mp3.displayName, format: .mp3, isBuiltIn: true)
    public static let alac = Preset(id: "builtin.alac", name: OutputFormat.lossless.displayName, format: .lossless, isBuiltIn: true)
    public static let macMP4 = Preset(id: "builtin.mp4", name: OutputFormat.mp4.displayName, format: .mp4, isBuiltIn: true)
    public static let originalVideo = Preset(id: "builtin.original-video", name: OutputFormat.originalVideo.displayName, format: .originalVideo, isBuiltIn: true)

    public static let builtIns: [Preset] = [appleM4A, originalAudio, mp3, alac, macMP4, originalVideo]

    public static func defaultPreset(for mode: MediaMode) -> Preset {
        mode == .music ? appleM4A : macMP4
    }

    // MARK: Export / import (JSON files)

    public static func exportJSON(_ presets: [Preset]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(presets)
    }

    public static func importJSON(_ data: Data) throws -> [Preset] {
        try JSONDecoder().decode([Preset].self, from: data)
    }
}
