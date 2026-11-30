import Foundation

/// One downloaded file inside a job.
public struct FinishedItem: Sendable, Equatable, Codable, Identifiable {
    public var id: String
    public var title: String
    public var filepath: String
    /// Final extension (m4a, opus, mp3, mp4…).
    public var ext: String?
    /// Source audio codec as yt-dlp reported it.
    public var sourceAudioCodec: String?
    /// Quality badge ("No re-encode · AAC 129 kbps").
    public var badge: String?
    public var isReencode: Bool
    /// MP4 only: QuickTime can play it (nil until checked).
    public var playable: Bool?
    /// The item's own page, as yt-dlp reported it (not the playlist's or channel's link).
    public var page: String?
    public var size: Int64?
    public var finishedAt: Date?
    /// From the finished file's tags (nil until read).
    public var artist: String?
    public var tagTitle: String?
}

/// An item that failed inside a playlist or channel job.
public struct ItemFailure: Sendable, Equatable, Codable {
    public var itemID: String?
    public var diagnosis: Diagnosis
}

/// A queued, running or finished download (SPEC §11 job states).
public struct DownloadJob: Sendable, Equatable, Codable, Identifiable {
    public enum State: String, Sendable, Codable {
        case queued, downloading, processing, paused, done, failed, cancelled

        public var isRunning: Bool { self == .downloading || self == .processing }
        public var isFinished: Bool { self == .done || self == .failed || self == .cancelled }
    }

    public let id: UUID
    public var request: JobRequest
    public var title: String
    public var state: State = .queued
    public var createdAt: Date
    public var startedAt: Date?
    public var finishedAt: Date?
    /// Argument list of the latest run, for "Copy command" and resuming.
    public var arguments: [String] = []
    /// "n of N".
    public var currentIndex: Int?
    public var totalCount: Int?
    public var currentTitle: String?
    /// Current file, 0…1 (nil: unknown size).
    public var fraction: Double?
    /// Bytes per second.
    public var speed: Double?
    /// Seconds left for the current file.
    public var eta: Int?
    /// Post-processing step ("Embedding cover").
    public var activity: String?
    public var finished: [FinishedItem] = []
    /// Private, removed or not yet released items (SPEC §13 "counted as skipped").
    public var skipped = 0
    /// Items already in the archive when the job started.
    public var alreadyInArchive = 0
    public var failures: [ItemFailure] = []
    /// Why the job failed or what went wrong along the way.
    public var diagnosis: Diagnosis?
    public var retries = 0
    /// Waiting (rate limit, network) until this time before it may run again.
    public var resumeAt: Date?
    /// Entry IDs from the probe, to count what the archive already has.
    public var expectedEntryIDs: [String]?
    /// Picture for the queue row (from the probe).
    public var thumbnailURL: URL?
    /// The format selector was relaxed after "Requested format is not available".
    public var relaxedFormat: Bool?
    /// Automatic retries used, per error kind (each kind has its own budget).
    public var retryCounts: [String: Int]?
    /// Items counted as skipped, so a resumed run doesn't count them twice.
    public var skippedIDs: [String]?

    public init(id: UUID = UUID(), request: JobRequest, title: String, createdAt: Date = Date(),
                expectedEntryIDs: [String]? = nil, thumbnailURL: URL? = nil) {
        self.id = id
        self.request = request
        self.title = title
        self.createdAt = createdAt
        self.expectedEntryIDs = expectedEntryIDs
        self.thumbnailURL = thumbnailURL
    }

    /// "Title (1A2B3C4D).log": easy to find in Finder, unique per job.
    public var logFileName: String {
        var name = String(title.map { "/:\\".contains($0) || $0.isNewline ? Character("-") : $0 }.prefix(80))
            .trimmingCharacters(in: .whitespaces)
        while name.hasPrefix(".") { name.removeFirst() }
        return "\(name.isEmpty ? "Download" : name) (\(id.uuidString.prefix(8))).log"
    }

    /// Items that ended this run: downloaded, skipped or failed.
    public var settledCount: Int { finished.count + skipped + failures.count }

    /// What this job will actually download: the list minus what the archive has,
    /// limited by the item picker and "stop after" (3 of a 243-video channel is 3).
    public var targetCount: Int? {
        guard var count = totalCount ?? request.itemCount else { return nil }
        if let ids = request.options.filters.selectedIDs { count = min(count, ids.count) }
        count -= alreadyInArchive
        if let max = request.options.filters.maxDownloads, max > 0 { count = min(count, max) }
        return Swift.max(count, settledCount, 1)
    }

    /// "n of N" for the item being worked on.
    public var currentNumber: Int? {
        guard let target = targetCount else { return nil }
        return Swift.min(settledCount + 1, target)
    }

    /// 0…1 for the whole job: items done (or skipped/failed) plus the current file.
    public var overallFraction: Double? {
        if state == .done { return 1 }
        guard let total = targetCount, total > 1 else { return fraction }
        return Swift.min(1, (Double(settledCount) + (fraction ?? 0)) / Double(total))
    }
}

public struct EngineSettings: Sendable, Equatable {
    public var tools: ToolPaths
    public var paths: AppPaths
    /// The app (or cdctl) executable that understands `--cover`.
    public var coverHookExecutable: String
    /// Jobs running at the same time (SPEC §5: default 3, 1–6).
    public var parallelJobs: Int
    public var network: NetworkOptions
    /// Settings ▸ Advanced: Cancel keeps the job's partial files, so Retry continues them.
    public var keepPartialFiles: Bool
    public var hardwareAV1: Bool

    public init(tools: ToolPaths, paths: AppPaths, coverHookExecutable: String, parallelJobs: Int = 3,
                network: NetworkOptions = NetworkOptions(), keepPartialFiles: Bool = false,
                hardwareAV1: Bool = Capabilities.hardwareAV1) {
        self.tools = tools
        self.paths = paths
        self.coverHookExecutable = coverHookExecutable
        self.parallelJobs = min(max(parallelJobs, 1), 6)
        self.network = network
        self.keepPartialFiles = keepPartialFiles
        self.hardwareAV1 = hardwareAV1
    }
}

public enum EngineEvent: Sendable, Equatable {
    case updated(DownloadJob)
    case removed(UUID)
}

/// The download queue (SPEC §5, §11): one yt-dlp process per job, up to N jobs in
/// parallel, pause = SIGINT (partial files stay), resume = same command again,
/// cancel = SIGINT + delete the job's temp folder. Updates are throttled to ≤ 10 Hz.
public actor DownloadEngine {
    public private(set) var settings: EngineSettings
    public nonisolated let events: AsyncStream<EngineEvent>
    private let continuation: AsyncStream<EngineEvent>.Continuation
    private let now: @Sendable () -> Date
    private let keepAwake = KeepAwake()

    private var jobs: [UUID: DownloadJob] = [:]
    private var order: [UUID] = []
    private var logs: [UUID: JobLog] = [:]
    private var running: [UUID: ProcessHandle] = [:]
    private var pauseRequested: Set<UUID> = []
    private var cancelRequested: Set<UUID> = []
    private var removeRequested: Set<UUID> = []
    /// Output of the current run only: retries and messages are decided from it.
    private var runLines: [UUID: [String]] = [:]
    private var itemSource: [UUID: String] = [:]
    private var lastEmit: [UUID: Date] = [:]
    private var wakeTask: Task<Void, Never>?

    public init(settings: EngineSettings, now: @escaping @Sendable () -> Date = { Date() }) {
        self.settings = settings
        self.now = now
        (events, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
    }

    // MARK: - Queue

    @discardableResult
    public func enqueue(_ request: JobRequest, title: String, expectedEntryIDs: [String]? = nil, thumbnailURL: URL? = nil) -> UUID {
        let job = DownloadJob(request: request, title: title, createdAt: now(), expectedEntryIDs: expectedEntryIDs, thumbnailURL: thumbnailURL)
        jobs[job.id] = job
        order.append(job.id)
        emit(job, force: true)
        schedule()
        return job.id
    }

    /// Jobs from a previous launch: running ones come back paused (SPEC §5: offer to resume).
    public func restore(_ saved: [DownloadJob]) {
        for var job in saved where jobs[job.id] == nil {
            if job.state.isRunning { job.state = .paused }
            job.fraction = nil
            job.speed = nil
            job.eta = nil
            job.activity = nil
            jobs[job.id] = job
            order.append(job.id)
            emit(job, force: true)
        }
        schedule()
    }

    public func allJobs() -> [DownloadJob] { order.compactMap { jobs[$0] } }
    public func job(_ id: UUID) -> DownloadJob? { jobs[id] }
    /// This launch's output, or the log saved by an earlier launch.
    public func log(for id: UUID) -> JobLog? {
        if let log = logs[id] { return log }
        return jobs[id].flatMap(savedLog(for:))
    }

    public func update(_ settings: EngineSettings) {
        self.settings = settings
        schedule()
    }

    public func pause(_ id: UUID) {
        guard var job = jobs[id] else { return }
        if let handle = running[id] {
            pauseRequested.insert(id)
            handle.interrupt()
            escalate(id, handle)
        } else if job.state == .queued {
            job.state = .paused
            store(job, force: true)
        }
    }

    public func resume(_ id: UUID) {
        guard var job = jobs[id], job.state == .paused || job.state == .failed || (job.state == .queued && job.resumeAt != nil) else { return }
        job.state = .queued
        job.resumeAt = nil
        job.failures = []
        job.diagnosis = nil
        store(job, force: true)
        schedule()
    }

    /// Starts a failed or finished job again from scratch (new arguments, fresh retries).
    public func retry(_ id: UUID) {
        guard var job = jobs[id], running[id] == nil else { return }
        job.state = .queued
        job.arguments = []
        job.retries = 0
        job.retryCounts = nil
        job.relaxedFormat = nil
        job.resumeAt = nil
        job.failures = []
        job.diagnosis = nil
        store(job, force: true)
        schedule()
    }

    public func cancel(_ id: UUID) {
        guard var job = jobs[id] else { return }
        if let handle = running[id] {
            cancelRequested.insert(id)
            handle.interrupt()
            escalate(id, handle)
        } else if !job.state.isFinished {
            job.state = .cancelled
            job.finishedAt = now()
            if !settings.keepPartialFiles { removeTempFolder(id) }
            store(job, force: true)
        }
    }

    /// Removes a job and its partial files. A running job is stopped first and
    /// disappears when its process has ended (its slot is released there).
    public func remove(_ id: UUID) {
        if let handle = running[id] {
            removeRequested.insert(id)
            handle.interrupt()
            escalate(id, handle)
            return
        }
        drop(id)
    }

    private func drop(_ id: UUID) {
        removeTempFolder(id)
        if let job = jobs[id] { try? FileManager.default.removeItem(at: logFile(for: job)) }
        jobs[id] = nil
        logs[id] = nil
        runLines[id] = nil
        order.removeAll { $0 == id }
        continuation.yield(.removed(id))
    }

    /// Library ▸ Remove from List: forgets finished files (the files themselves stay).
    public func forget(files: Set<String>, in id: UUID) {
        guard var job = jobs[id] else { return }
        job.finished.removeAll { files.contains($0.filepath) }
        store(job, force: true)
    }

    /// Waits until the job is finished, paused, or waiting to retry.
    public func waitForCompletion(of id: UUID) async -> DownloadJob? {
        while let job = jobs[id], !(job.state.isFinished || job.state == .paused || (job.state == .queued && job.resumeAt != nil && running[id] == nil)) {
            try? await Task.sleep(for: .milliseconds(200))
        }
        return jobs[id]
    }

    // MARK: - Running

    private func schedule() {
        let current = now()
        var free = settings.parallelJobs - running.count
        var nextWake: Date?
        for id in order where free > 0 {
            guard let job = jobs[id], job.state == .queued, running[id] == nil else { continue }
            if let resumeAt = job.resumeAt, resumeAt > current {
                nextWake = min(nextWake ?? resumeAt, resumeAt)
                continue
            }
            free -= 1
            start(id)
        }
        wakeTask?.cancel()
        if let nextWake {
            let delay = max(0.05, nextWake.timeIntervalSince(current))
            wakeTask = Task {
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self.wake()
            }
        }
    }

    private func wake() {
        schedule()
    }

    private func start(_ id: UUID) {
        guard var job = jobs[id] else { return }
        let handle = ProcessHandle()
        running[id] = handle
        job.state = .downloading
        job.startedAt = job.startedAt ?? now()
        job.resumeAt = nil
        job.activity = "Starting"
        store(job, force: true)
        keepAwake.begin()
        Task { await self.execute(id, handle: handle) }
    }

    private func execute(_ id: UUID, handle: ProcessHandle) async {
        guard var job = jobs[id], !removeRequested.contains(id) else {
            finish(id, exit: nil, launchFailure: nil)
            return
        }
        let temp = settings.paths.partialFolder(forJob: id)
        let context = BuildContext(tools: settings.tools, coverHookExecutable: settings.coverHookExecutable,
                                   tempFolder: temp.path, hardwareAV1: settings.hardwareAV1, network: settings.network)
        // The command is rebuilt for every run, never reused from an earlier one: the app may
        // have moved, settings may have changed, and "stop after N" counts only what is left.
        var request = job.request
        if let max = request.options.filters.maxDownloads, max > 0, !job.finished.isEmpty {
            let left = max - job.finished.count
            guard left > 0 else {
                jobs[id] = job
                finish(id, exit: ProcessExit(status: 0, signaled: false), launchFailure: nil)
                return
            }
            request.options.filters.maxDownloads = left
        }
        do {
            var arguments = try ArgumentBuilder.arguments(for: request, context: context)
            if job.relaxedFormat == true { arguments = ArgumentBuilder.relaxingFormat(arguments) ?? arguments }
            job.arguments = arguments
        } catch {
            let reason = error == .invalidExtraArguments
                ? "ERROR: The extra yt-dlp arguments can't be read (check the quotes)."
                : "ERROR: Only http(s) links can be downloaded."
            jobs[id] = job
            finish(id, exit: nil, launchFailure: Diagnosis(kind: .other, line: reason))
            return
        }
        try? FileManager.default.createDirectory(atPath: job.request.destinationFolder, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        if let expected = job.expectedEntryIDs, job.request.usesArchive {
            // What the archive had before this job: its own downloads don't count.
            let own = Set(job.finished.map(\.id))
            job.alreadyInArchive = ArchiveFile.count(of: expected.filter { !own.contains($0) }, in: job.request.archiveFile)
        }
        jobs[id] = job
        runLines[id] = []
        if logs[id] == nil, let saved = savedLog(for: job) { logs[id] = saved } // runs from earlier launches
        logs[id, default: JobLog()].append("$ " + ArgumentBuilder.commandLine(arguments: job.arguments, tools: settings.tools))

        let (lines, sink) = AsyncStream<String>.makeStream()
        let consumer = Task { for await line in lines { self.apply(line, to: id) } }
        let exit: ProcessExit
        do {
            // Start yt-dlp from its own version folder (behind the tools/yt-dlp symlink), so
            // a tool update during the download can't pull the folder out from under it.
            exit = try await JobRunner.run(executable: URL(filePath: settings.tools.ytDlp).resolvingSymlinksInPath(), arguments: job.arguments,
                                           environment: JobRunner.environment(for: settings.tools), handle: handle) { sink.yield($0) }
        } catch {
            sink.finish()
            await consumer.value
            finish(id, exit: nil, launchFailure: Diagnosis(kind: .toolMissing, line: "ERROR: yt-dlp could not start: \(error.localizedDescription)"))
            return
        }
        sink.finish()
        await consumer.value
        finish(id, exit: exit, launchFailure: nil)
    }

    private func apply(_ line: String, to id: UUID) {
        logs[id, default: JobLog()].append(line)
        runLines[id, default: []].append(line)
        guard var job = jobs[id] else { return }
        var important = false
        switch LineProtocolParser.parse(line) {
        case let .item(item):
            job.currentIndex = item.playlistIndex ?? (job.currentIndex.map { $0 + 1 } ?? 1)
            job.totalCount = item.entryCount ?? job.totalCount ?? (job.request.kind.isCollection ? job.request.itemCount : 1)
            job.currentTitle = item.title
            job.fraction = 0
            job.speed = nil
            job.eta = nil
            job.activity = nil
            job.state = .downloading
            itemSource[id] = item.webpageURL
            important = true
        case let .progress(progress):
            job.fraction = progress.fraction
            job.speed = progress.speed
            job.eta = progress.eta
        case let .postprocess(step):
            guard step.status == .started else { break }
            job.activity = step.activity
            job.state = .processing
            important = true
        case let .done(done):
            let format = ArgumentBuilder.effectiveFormat(for: job.request)
            let verdict = done.quality(for: format)
            let item = FinishedItem(id: done.id ?? UUID().uuidString, title: done.title ?? job.currentTitle ?? job.title,
                                    filepath: done.filepath ?? "", ext: done.ext, sourceAudioCodec: done.acodec,
                                    badge: verdict.badge, isReencode: verdict.isReencode, playable: nil,
                                    page: itemSource[id], size: Self.size(of: done.filepath), finishedAt: now())
            job.finished.append(item)
            job.fraction = nil
            job.activity = nil
            if let path = done.filepath, !path.isEmpty {
                WhereFroms.set([itemSource[id] ?? job.request.url.absoluteString], on: path)
                let ffprobe = settings.tools.ffprobe
                Task {
                    guard let tags = try? await MediaInfo.inspect(URL(filePath: path), ffprobe: ffprobe)?.tags else { return }
                    self.setTags(artist: tags["artist"], title: tags["title"], item: item.id, filepath: path, in: id)
                }
                // QuickTime never plays MKV, so only the MP4 preset is checked.
                if format == .mp4 {
                    Task {
                        let playable = await Playability.isPlayable(URL(filePath: path))
                        self.setPlayable(playable, item: item.id, filepath: path, in: id)
                    }
                }
            }
            important = true
        case let .log(log):
            guard log.level == .error, !pauseRequested.contains(id), !cancelRequested.contains(id), !removeRequested.contains(id),
                  let diagnosis = ErrorInterpreter.diagnose(line: line) else { break }
            if diagnosis.countsAsSkipped {
                // A resumed run meets the same private video again: count it once.
                if let item = diagnosis.itemID {
                    if !(job.skippedIDs ?? []).contains(item) {
                        job.skippedIDs = (job.skippedIDs ?? []) + [item]
                        job.skipped += 1
                    }
                } else {
                    job.skipped += 1
                }
            } else {
                job.failures.append(ItemFailure(itemID: diagnosis.itemID, diagnosis: diagnosis))
            }
            important = true
        }
        store(job, force: important)
    }

    private func setPlayable(_ playable: Bool, item: String, filepath: String, in id: UUID) {
        guard var job = jobs[id], let index = job.finished.firstIndex(where: { $0.id == item && $0.filepath == filepath }) else { return }
        job.finished[index].playable = playable
        store(job, force: true)
    }

    private func setTags(artist: String?, title: String?, item: String, filepath: String, in id: UUID) {
        guard var job = jobs[id], let index = job.finished.firstIndex(where: { $0.id == item && $0.filepath == filepath }) else { return }
        job.finished[index].artist = artist
        job.finished[index].tagTitle = title
        store(job, force: true)
    }

    private static func size(of path: String?) -> Int64? {
        guard let path, let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return (attributes[.size] as? NSNumber)?.int64Value
    }

    private func finish(_ id: UUID, exit: ProcessExit?, launchFailure: Diagnosis?) {
        if running.removeValue(forKey: id) != nil { keepAwake.end() }
        itemSource[id] = nil
        let lines = runLines.removeValue(forKey: id) ?? []
        if removeRequested.remove(id) != nil || jobs[id] == nil {
            pauseRequested.remove(id)
            cancelRequested.remove(id)
            if jobs[id] != nil { drop(id) }
            schedule()
            return
        }
        guard var job = jobs[id] else { return }
        job.fraction = nil
        job.speed = nil
        job.eta = nil
        job.activity = nil
        // A run that already ended well stays done, even if Pause or Cancel came too late.
        let succeeded = launchFailure == nil && exit?.succeeded == true
        if succeeded {
            pauseRequested.remove(id)
            cancelRequested.remove(id)
        }
        if cancelRequested.remove(id) != nil {
            pauseRequested.remove(id)
            job.state = .cancelled
            job.finishedAt = now()
            if !settings.keepPartialFiles { removeTempFolder(id) }
        } else if pauseRequested.remove(id) != nil {
            job.state = .paused
        } else if let launchFailure {
            job.state = .failed
            job.finishedAt = now()
            job.diagnosis = launchFailure
        } else if succeeded {
            job.finishedAt = now()
            let sawItems = lines.contains { $0.hasPrefix(LineProtocolParser.itemPrefix) }
            if job.request.kind.isCollection, !sawItems, job.finished.isEmpty, job.alreadyInArchive == 0,
               job.expectedEntryIDs?.isEmpty ?? true {
                // yt-dlp ends "successfully" on an empty list (e.g. a "Topic" channel's uploads).
                job.state = .failed
                job.diagnosis = Diagnosis(kind: .other, line: "ERROR: Nothing to download: this list is empty.")
            } else {
                job.state = .done
                job.diagnosis = job.failures.isEmpty ? nil : ErrorInterpreter.diagnose(lines: lines)
            }
            removeTempFolder(id)
        } else {
            let diagnosis = ErrorInterpreter.diagnose(lines: lines)
            job.diagnosis = diagnosis
            let errors = lines.filter { LogLine($0).level == .error }
            let onlySkips = !errors.isEmpty && errors.allSatisfy { ErrorInterpreter.diagnose(line: $0)?.countsAsSkipped == true }
            if job.request.kind.isCollection && onlySkips {
                // Private or upcoming items only: the list itself went fine.
                job.state = .done
                job.finishedAt = now()
                removeTempFolder(id)
            } else if !retryIfUseful(&job, diagnosis) {
                job.state = job.finished.isEmpty ? .failed : .done
                job.finishedAt = now()
            }
        }
        store(job, force: true)
        saveLog(id)
        schedule()
    }

    /// Automatic second tries (SPEC §13), each error kind with its own budget.
    private func retryIfUseful(_ job: inout DownloadJob, _ diagnosis: Diagnosis?) -> Bool {
        guard let kind = diagnosis?.kind else { return false }
        let used = job.retryCounts?[kind.rawValue] ?? 0
        switch kind {
        case .formatUnavailable where used < 1:
            guard ArgumentBuilder.relaxingFormat(job.arguments) != nil else { return false }
            job.relaxedFormat = true
        case .rateLimited where used < 3:
            // Pause 30 minutes, then continue at Gentle pace.
            job.request.options.pace = .gentle
            job.resumeAt = now().addingTimeInterval(30 * 60)
        case .network where used < 2:
            job.resumeAt = now().addingTimeInterval(Double(used + 1) * 15)
        default:
            return false
        }
        job.retryCounts = (job.retryCounts ?? [:]).merging([kind.rawValue: used + 1]) { _, new in new }
        job.retries += 1
        job.state = .queued
        job.failures = []
        return true
    }

    /// yt-dlp normally stops within a second of SIGINT; force it after 10 s.
    private func escalate(_ id: UUID, _ handle: ProcessHandle) {
        Task {
            try? await Task.sleep(for: .seconds(10))
            if self.isStillRunning(id, handle) { handle.forceStop() }
        }
    }

    private func isStillRunning(_ id: UUID, _ handle: ProcessHandle) -> Bool {
        running[id] === handle
    }

    private func removeTempFolder(_ id: UUID) {
        try? FileManager.default.removeItem(at: settings.paths.partialFolder(forJob: id))
    }

    // MARK: - Log files

    /// One file per job, written after every run and deleted with the job.
    private func logFile(for job: DownloadJob) -> URL {
        settings.paths.logs.appending(path: job.logFileName)
    }

    private func saveLog(_ id: UUID) {
        guard let job = jobs[id], let log = logs[id] else { return }
        try? FileManager.default.createDirectory(at: settings.paths.logs, withIntermediateDirectories: true)
        try? Data((log.text + "\n").utf8).write(to: logFile(for: job), options: .atomic)
    }

    private func savedLog(for job: DownloadJob) -> JobLog? {
        guard let text = try? String(contentsOf: logFile(for: job), encoding: .utf8) else { return nil }
        var log = JobLog()
        log.append(contentsOf: text.split(separator: "\n").map(String.init))
        return log
    }

    private func store(_ job: DownloadJob, force: Bool) {
        jobs[job.id] = job
        emit(job, force: force)
    }

    private func emit(_ job: DownloadJob, force: Bool) {
        let current = now()
        if !force, let last = lastEmit[job.id], current.timeIntervalSince(last) < 0.1 { return }
        lastEmit[job.id] = current
        continuation.yield(.updated(job))
    }
}

/// yt-dlp's download archive: one "extractor id" line per finished item.
public enum ArchiveFile {
    public static func ids(in path: String) -> Set<String> {
        guard let text = try? String(contentsOfFile: path, encoding: .utf8) else { return [] }
        return Set(text.split(whereSeparator: \.isNewline).compactMap { line in
            line.split(separator: " ", maxSplits: 1).last.map(String.init)
        })
    }

    public static func count(of ids: [String], in path: String) -> Int {
        let archived = Self.ids(in: path)
        return ids.filter(archived.contains).count
    }
}
