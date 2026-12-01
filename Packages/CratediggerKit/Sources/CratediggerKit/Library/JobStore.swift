import Foundation

/// Queue and history on disk (`jobs.json` in Application Support): plain Codable
/// JSON, written atomically (decision in docs/PLAN.md, M3). Nothing is ever lost by
/// opening the app: jobs this version can't read are written back unchanged, a
/// damaged file is set aside, and the last good list is kept as a backup.
public actor JobStore {
    public nonisolated let file: URL
    public nonisolated var backup: URL { file.deletingPathExtension().appendingPathExtension("backup.json") }
    /// The jobs as they were last written: the history can be long, and most of it never changes.
    private var written: [UUID: (job: DownloadJob, json: Data)] = [:]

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
        /// The file is there, can't be read and can't be set aside: don't write over it.
        public var isLocked = false
    }

    public func load() -> Loaded {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            // The first launch, or the list was lost: then the last good one comes back.
            return (try? Data(contentsOf: backup)).flatMap(Self.parse) ?? Loaded()
        } catch {
            return setAside()
        }
        if let loaded = Self.parse(data) {
            if !loaded.jobs.isEmpty || !loaded.unreadable.isEmpty { try? data.write(to: backup, options: .atomic) }
            return loaded
        }
        return setAside()
    }

    /// Unreadable, cut off or not JSON at all: kept under another name, and back to the last good list.
    private func setAside() -> Loaded {
        let stamp = Date().formatted(.iso8601.dateSeparator(.omitted).timeSeparator(.omitted))
        let damaged = file.deletingLastPathComponent().appending(path: "jobs damaged \(stamp).json")
        let manager = FileManager.default
        var loaded = (try? Data(contentsOf: backup)).flatMap(Self.parse) ?? Loaded()
        loaded.damagedFile = damaged
        if (try? manager.copyItem(at: file, to: damaged)) == nil, (try? manager.moveItem(at: file, to: damaged)) == nil {
            loaded.damagedFile = file
            loaded.isLocked = true
        }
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
        let encoder = Self.encoder()
        var next: [UUID: (job: DownloadJob, json: Data)] = [:]
        next.reserveCapacity(jobs.count)
        var items: [Data] = []
        for job in jobs.map(\.forDisk) {
            let entry = if let known = written[job.id], known.job == job { known } else { (job: job, json: try encoder.encode(job)) }
            next[job.id] = entry
            items.append(entry.json)
        }
        written = next
        try Self.write(items + unreadable, to: file)
    }

    /// Synchronous save, for the moment the app quits.
    public nonisolated static func write(_ jobs: [DownloadJob], keeping unreadable: [Data] = [], to file: URL) throws {
        let encoder = encoder()
        try write(try jobs.map { try encoder.encode($0.forDisk) } + unreadable, to: file)
    }

    private nonisolated static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    private nonisolated static func write(_ items: [Data], to file: URL) throws {
        var data = Data(#"{"formatVersion":1,"jobs":["#.utf8)
        data.reserveCapacity(items.reduce(64) { $0 + $1.count + 2 })
        for (index, item) in items.enumerated() {
            if index > 0 { data.append(contentsOf: [0x2C, 0x0A]) } // ",\n"
            data.append(item)
        }
        data.append(Data("]}".utf8))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: file, options: .atomic)
    }
}

public extension DownloadJob {
    /// What is worth keeping: no progress numbers (another run brings its own), and no command
    /// of a finished job (it is built anew).
    var forDisk: DownloadJob {
        var job = self
        job.fraction = nil
        job.speed = nil
        job.eta = nil
        job.activity = nil
        if job.state == .processing { job.state = .downloading }
        if job.state.isFinished { job.arguments = [] }
        return job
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
