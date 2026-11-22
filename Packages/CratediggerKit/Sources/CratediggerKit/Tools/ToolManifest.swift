import Foundation

/// `tools/manifest.json`: what is installed, from where, verified how (SPEC §12).
public struct ToolManifest: Codable, Sendable, Equatable {
    public struct Entry: Codable, Sendable, Equatable {
        public var version: String
        /// SHA-256 of the downloaded asset, as published next to it.
        public var sha256: String
        public var installedAt: Date
        public var source: URL
        public var bytes: Int64?

        public init(version: String, sha256: String, installedAt: Date, source: URL, bytes: Int64? = nil) {
            self.version = version
            self.sha256 = sha256
            self.installedAt = installedAt
            self.source = source
            self.bytes = bytes
        }
    }

    public var formatVersion = 1
    /// Keyed by `ToolKind.rawValue` (stays readable and tolerant of future tools).
    public var tools: [String: Entry] = [:]
    public var channel: UpdateChannel = .stable
    public var lastUpdateCheck: Date?

    public init() {}

    public subscript(kind: ToolKind) -> Entry? {
        get { tools[kind.rawValue] }
        set { tools[kind.rawValue] = newValue }
    }

    enum CodingKeys: String, CodingKey { case formatVersion, tools, channel, lastUpdateCheck }

    public init(from decoder: any Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        formatVersion = (try? c.decodeIfPresent(Int.self, forKey: .formatVersion)) ?? 1
        // One unreadable entry (an older or newer app wrote it) must not drop the others.
        tools = ((try? c.decodeIfPresent([String: LossyEntry].self, forKey: .tools)) ?? [:]).compactMapValues(\.entry)
        channel = (try? c.decodeIfPresent(UpdateChannel.self, forKey: .channel)) ?? .stable
        lastUpdateCheck = try? c.decodeIfPresent(Date.self, forKey: .lastUpdateCheck)
    }

    struct LossyEntry: Decodable {
        let entry: Entry?
        init(from decoder: any Decoder) throws { entry = try? Entry(from: decoder) }
    }

    /// Missing or unreadable file → empty manifest (tools get reinstalled).
    public static func load(from url: URL) -> ToolManifest {
        guard let data = try? Data(contentsOf: url) else { return ToolManifest() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(ToolManifest.self, from: data)) ?? ToolManifest()
    }

    public func save(to url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(self).write(to: url, options: .atomic)
    }
}
