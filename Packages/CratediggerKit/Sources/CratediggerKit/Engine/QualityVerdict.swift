import Foundation

/// Per-item quality truth shown as a badge ("No re-encode · AAC 129 kbps").
///
/// Derived from `YTDLP_DONE`, which reports the *source* codec and the *final*
/// extension (SPEC §7 notes, verified: `m4a` + `mp4a.40.2` = remux,
/// `m4a` + `opus` = converted, `mp3` + `mp3` = kept).
public enum QualityVerdict: Sendable, Equatable {
    /// The source stream was copied as-is.
    case noReencode(codec: String?, kbps: Int?)
    /// Lossy source re-encoded into another lossy codec.
    case converted(from: String?, to: String?)
    /// Decoded into a lossless container (ALAC/FLAC): no further loss.
    case lossless(codec: String)
    case unknown

    public var badge: String? {
        switch self {
        case let .noReencode(codec, kbps):
            var text = localized("No re-encode")
            if let codec { text += " · \(codec)" }
            if let kbps, codec != nil { text += " \(kbps) kbps" }
            return text
        case let .converted(from, to):
            guard let from, let to else { return localized("Converted") }
            return localized("Converted · \(from) → \(to)")
        case let .lossless(codec):
            return localized("No further loss · \(codec)")
        case .unknown:
            return nil
        }
    }

    public var isReencode: Bool {
        if case .converted = self { return true }
        return false
    }

    public static func evaluate(_ done: ItemDone, format: OutputFormat?) -> QualityVerdict {
        let ext = done.ext?.lowercased()
        let video = meaningful(done.vcodec)
        let audio = meaningful(done.acodec)

        // v1 never re-encodes video: MP4 and MKV are remuxes of the source streams.
        // Music jobs judge the audio only, even when it came out of a muxed video file
        // (sites without audio-only streams); the source vcodec is irrelevant there.
        let audioOnly = format?.mode == .music || ext.map(audioExtensions.contains) == true
        if let video, !audioOnly {
            return .noReencode(codec: AudioCodec.videoDisplayName(video), kbps: nil)
        }
        guard let ext else { return .unknown }
        if format == .lossless || ext == "flac" || ext == "wav" || ext == "aiff" {
            return .lossless(codec: ext == "flac" ? "FLAC" : ext == "wav" ? "WAV" : ext == "aiff" ? "AIFF" : "ALAC")
        }
        guard let audio else { return .unknown }
        let source = AudioCodec(codecString: audio)
        let kbps = done.abr.flatMap { $0 > 0 ? Int($0.rounded()) : nil }
        if source.containers.contains(ext) {
            return .noReencode(codec: source.displayName, kbps: kbps)
        }
        return .converted(from: source.displayName, to: AudioCodec.targetName(forExtension: ext))
    }

    /// What to expect of a list before its items are known. YouTube always offers AAC and
    /// Opus, so there only presets that change the codec convert; elsewhere it depends.
    public static func expected(for request: JobRequest) -> QualityVerdict {
        switch ArgumentBuilder.effectiveFormat(for: request) {
        case .m4a: request.site == .youtube ? .noReencode(codec: "AAC", kbps: nil) : .unknown
        case .mp3: request.site == .youtube ? .converted(from: "AAC/Opus", to: "MP3") : .unknown
        case .lossless: .lossless(codec: request.options.losslessCodec == .flac ? "FLAC" : "ALAC")
        case .originalAudio, .mp4, .originalVideo: .noReencode(codec: nil, kbps: nil)
        }
    }

    static let audioExtensions: Set<String> = ["m4a", "mp3", "opus", "ogg", "oga", "flac", "wav", "aiff", "aac", "m4b", "mka"]

    private static func meaningful(_ codec: String?) -> String? {
        guard let codec = codec?.trimmingCharacters(in: .whitespaces).lowercased(),
              !codec.isEmpty, codec != "none", codec != "na" else { return nil }
        return codec
    }
}

/// Codec families and the containers that hold them without re-encoding.
enum AudioCodec: Equatable {
    case aac, mp3, opus, vorbis, flac, alac, pcm, ac3, eac3, other(String)

    init(codecString: String) {
        let codec = codecString.lowercased()
        switch true {
        // MP3 inside MP4 ("mp4a.6b", "mp4a.40.34") must be checked before plain "mp4a" (AAC).
        case codec.hasPrefix("mp3"), codec == "mp4a.40.34", codec.hasPrefix("mp4a.6b"): self = .mp3
        case codec.hasPrefix("mp4a"), codec.hasPrefix("aac"): self = .aac
        case codec.hasPrefix("opus"): self = .opus
        case codec.hasPrefix("vorbis"): self = .vorbis
        case codec.hasPrefix("flac"): self = .flac
        case codec.hasPrefix("alac"): self = .alac
        case codec.hasPrefix("pcm"), codec == "wav": self = .pcm
        case codec.hasPrefix("ec-3"), codec.hasPrefix("eac3"): self = .eac3
        case codec.hasPrefix("ac-3"), codec.hasPrefix("ac3"): self = .ac3
        default: self = .other(codecString)
        }
    }

    var displayName: String {
        switch self {
        case .aac: "AAC"
        case .mp3: "MP3"
        case .opus: "Opus"
        case .vorbis: "Vorbis"
        case .flac: "FLAC"
        case .alac: "ALAC"
        case .pcm: "PCM"
        case .ac3: "AC-3"
        case .eac3: "E-AC-3"
        case let .other(name): name
        }
    }

    /// Extensions that can carry this codec as a plain stream copy.
    var containers: Set<String> {
        switch self {
        case .aac: ["m4a", "mp4", "m4b", "aac", "mka"]
        case .mp3: ["mp3", "mka"]
        case .opus: ["opus", "ogg", "webm", "mka"]
        case .vorbis: ["ogg", "oga", "webm", "mka"]
        case .flac: ["flac", "mka"]
        case .alac: ["m4a", "mka"]
        case .pcm: ["wav", "aiff", "mka"]
        case .ac3, .eac3: ["m4a", "mp4", "mka"]
        case .other: ["mka"]
        }
    }

    static func targetName(forExtension ext: String) -> String? {
        switch ext {
        case "m4a", "aac", "m4b": "AAC"
        case "mp3": "MP3"
        case "opus": "Opus"
        case "ogg", "oga": "Vorbis"
        case "flac": "FLAC"
        case "wav": "WAV"
        default: nil
        }
    }

    static func videoDisplayName(_ codec: String) -> String {
        switch true {
        case codec.hasPrefix("avc1"), codec.hasPrefix("h264"): "H.264"
        case codec.hasPrefix("hvc1"), codec.hasPrefix("hev1"), codec.hasPrefix("h265"): "HEVC"
        case codec.hasPrefix("av01"): "AV1"
        case codec.hasPrefix("vp09"), codec.hasPrefix("vp9"): "VP9"
        case codec.hasPrefix("vp8"): "VP8"
        default: codec
        }
    }
}
