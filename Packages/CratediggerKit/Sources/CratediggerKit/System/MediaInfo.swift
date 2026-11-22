import Foundation

/// What `ffprobe` sees in a finished file: streams, embedded cover, tags.
public struct MediaInfo: Sendable, Equatable {
    public struct Stream: Sendable, Equatable {
        public var type: String
        public var codec: String
        public var width: Int?
        public var height: Int?
        public var isAttachedPicture: Bool
    }

    public var streams: [Stream]
    /// Format and stream tags merged, keys lowercased (Opus keeps its tags on the stream).
    public var tags: [String: String]
    public var duration: Double?

    public var audioCodec: String? { streams.first { $0.type == "audio" }?.codec }
    public var videoCodec: String? { streams.first { $0.type == "video" && !$0.isAttachedPicture }?.codec }
    public var cover: Stream? { streams.first(where: \.isAttachedPicture) }

    public static func inspect(_ file: URL, ffprobe: String) async throws -> MediaInfo? {
        let result = try await ProcessRunner.run(URL(filePath: ffprobe),
                                                 arguments: ["-v", "error", "-show_streams", "-show_format", "-of", "json", file.path],
                                                 timeout: .seconds(60))
        guard result.succeeded else { return nil }
        return parse(Data(result.output.utf8))
    }

    public static func parse(_ data: Data) -> MediaInfo? {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        var tags: [String: String] = [:]
        func merge(_ raw: Any?) {
            for (key, value) in raw as? [String: Any] ?? [:] {
                if let text = value as? String, tags[key.lowercased()] == nil { tags[key.lowercased()] = text }
            }
        }
        let format = json["format"] as? [String: Any]
        merge(format?["tags"])
        let streams = (json["streams"] as? [[String: Any]] ?? []).map { stream -> Stream in
            merge(stream["tags"])
            let disposition = stream["disposition"] as? [String: Any]
            return Stream(type: stream["codec_type"] as? String ?? "", codec: stream["codec_name"] as? String ?? "",
                          width: (stream["width"] as? NSNumber)?.intValue, height: (stream["height"] as? NSNumber)?.intValue,
                          isAttachedPicture: (disposition?["attached_pic"] as? NSNumber)?.intValue == 1)
        }
        let duration = (format?["duration"] as? String).flatMap(Double.init)
        return MediaInfo(streams: streams, tags: tags, duration: duration)
    }
}

extension QualityVerdict {
    /// The badge before downloading, from the probe's selected format (SPEC §11).
    public static func predict(for item: ProbeItem, format: OutputFormat) -> QualityVerdict {
        let source = AudioCodec(codecString: item.acodec ?? "")
        let ext: String? = switch format {
        case .m4a: source == .mp3 ? "mp3" : "m4a"
        case .originalAudio:
            switch source {
            case .aac: "m4a"
            case .mp3: "mp3"
            case .opus: "opus"
            case .vorbis: "ogg"
            case .flac: "flac"
            default: item.ext
            }
        case .mp3: "mp3"
        case .lossless: "m4a"
        case .mp4: "mp4"
        case .originalVideo: "mkv"
        }
        let done = ItemDone(ext: ext, acodec: item.acodec, vcodec: format.mode == .video ? item.vcodec : nil, abr: item.abr)
        return evaluate(done, format: format)
    }
}
