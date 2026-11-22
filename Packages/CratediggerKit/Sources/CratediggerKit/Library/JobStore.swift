import Foundation

/// Queue and history on disk (`jobs.json` in Application Support): plain Codable
/// JSON, written atomically (decision in docs/PLAN.md, M3). A job that can't be
/// read (written by a newer or older app) is skipped, never the whole file.
public actor JobStore {
    public nonisolated let file: URL

    public init(file: URL) {
        self.file = file
    }

    public static func standard(_ paths: AppPaths = .standard()) -> JobStore {
        JobStore(file: paths.applicationSupport.appending(path: "jobs.json"))
    }

    struct Envelope: Codable {
        var formatVersion = 1
        var jobs: [Lossy]
    }

    struct Lossy: Codable {
        var job: DownloadJob?
        init(_ job: DownloadJob) { self.job = job }
        init(from decoder: any Decoder) throws { job = try? DownloadJob(from: decoder) }
        func encode(to encoder: any Encoder) throws { try job.encode(to: encoder) }
    }

    public func load() -> [DownloadJob] {
        guard let data = try? Data(contentsOf: file) else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return ((try? decoder.decode(Envelope.self, from: data))?.jobs ?? []).compactMap(\.job)
    }

    public func save(_ jobs: [DownloadJob]) throws {
        try Self.write(jobs, to: file)
    }

    /// Synchronous save, for the moment the app quits.
    public nonisolated static func write(_ jobs: [DownloadJob], to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try encoder.encode(Envelope(jobs: jobs.map(Lossy.init))).write(to: file, options: .atomic)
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
