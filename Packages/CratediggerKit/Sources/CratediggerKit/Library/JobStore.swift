import Foundation

/// Queue and history on disk (`jobs.json` in Application Support): plain Codable
/// JSON, written atomically (decision in docs/PLAN.md, M3). Nothing is ever lost by
/// opening the app: jobs this version can't read are written back unchanged, a
/// damaged file is set aside, and the last good list is kept as a backup.
public actor JobStore {
    public nonisolated let file: URL
    public nonisolated var backup: URL { file.deletingPathExtension().appendingPathExtension("backup.json") }

    public init(file: URL) {
        self.file = file
    }

    public static func standard(_ paths: AppPaths = .standard()) -> JobStore {
        JobStore(file: paths.applicationSupport.appending(path: "jobs.json"))
    }

    public struct Loaded: Sendable {
        public var jobs: [DownloadJob] = []
        /// Raw JSON of jobs written by another app version: keep them when saving.
        public var unreadable: [Data] = []
        /// Where the damaged file went, if it was damaged.
        public var damagedFile: URL?
    }

    public func load() -> Loaded {
        guard let data = try? Data(contentsOf: file) else { return Loaded() }
        if let loaded = Self.parse(data) {
            if !loaded.jobs.isEmpty || !loaded.unreadable.isEmpty { try? data.write(to: backup, options: .atomic) }
            return loaded
        }
        // Cut off or not JSON at all: set it aside and go back to the last good list.
        let stamp = Date().formatted(.iso8601.dateSeparator(.omitted).timeSeparator(.omitted))
        let damaged = file.deletingLastPathComponent().appending(path: "jobs damaged \(stamp).json")
        try? FileManager.default.copyItem(at: file, to: damaged)
        var loaded = (try? Data(contentsOf: backup)).flatMap(Self.parse) ?? Loaded()
        loaded.damagedFile = damaged
        return loaded
    }

    static func parse(_ data: Data) -> Loaded? {
        guard let envelope = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let items = envelope["jobs"] as? [Any] else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var loaded = Loaded()
        for item in items {
            guard !(item is NSNull), let raw = try? JSONSerialization.data(withJSONObject: item, options: [.fragmentsAllowed]) else { continue }
            if let job = try? decoder.decode(DownloadJob.self, from: raw) {
                loaded.jobs.append(job)
            } else {
                loaded.unreadable.append(raw)
            }
        }
        return loaded
    }

    public func save(_ jobs: [DownloadJob], keeping unreadable: [Data] = []) throws {
        try Self.write(jobs, keeping: unreadable, to: file)
    }

    /// Synchronous save, for the moment the app quits.
    public nonisolated static func write(_ jobs: [DownloadJob], keeping unreadable: [Data] = [], to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var items = try jobs.map { try encoder.encode($0) }
        items += unreadable
        var data = Data(#"{"formatVersion":1,"jobs":["#.utf8)
        data.append(Data(items.joined(separator: Data(",\n".utf8))))
        data.append(Data("]}".utf8))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}

/// "Never duplicate" (SPEC §5): a link already in the queue gets focused, one already
/// downloaded asks "Downloaded on <date>. Download again?".
public enum DuplicateCheck {
    public enum Result: Equatable, Sendable {
        case none
        case inQueue(UUID)
        case downloaded(UUID, Date)
    }

    public static func check(_ url: URL, format: OutputFormat? = nil, in jobs: [DownloadJob]) -> Result {
        let key = url.absoluteString
        let same = jobs.filter { $0.request.url.absoluteString == key && (format == nil || $0.request.format == format) }
        if let active = same.first(where: { !$0.state.isFinished }) { return .inQueue(active.id) }
        if let done = same.filter({ $0.state == .done && !$0.finished.isEmpty }).max(by: { ($0.finishedAt ?? .distantPast) < ($1.finishedAt ?? .distantPast) }) {
            return .downloaded(done.id, done.finishedAt ?? done.createdAt)
        }
        return .none
    }
}
