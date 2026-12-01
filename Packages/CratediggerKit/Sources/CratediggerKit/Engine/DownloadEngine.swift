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
    /// Album, album artist and track number, for downloading this item again on its own.
    public var tags: [String: String]?
}

/// An item that failed inside a playlist or channel job.
public struct ItemFailure: Sendable, Equatable, Codable {
    public var itemID: String?
    public var diagnosis: Diagnosis
    /// From an earlier run; the one that is waiting or running tries it again.
    public var pending: Bool?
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
    /// Taken off the queue, but its files stay in the Library.
    public var hiddenFromQueue: Bool?
    /// "Retry failed items": only these, until a run has really ended.
    public var retryIDs: [String]?
    /// Where this job's partial files are (the setting may change while it is paused).
    public var partialFolder: String?
    /// Was running or waiting when the app ended: offered again at the next launch.
    public var interrupted: Bool?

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
    public var settledCount: Int { finished.count + skipped + failures.count { $0.pending != true } }

    /// What this job will actually download: the list minus what the archive has,
    /// limited by the item picker and "stop after" (3 of a 243-video channel is 3).
    public var targetCount: Int? {
        // Of a list of lists only the albums are known, not how many tracks they hold.
        guard !request.isListOfLists, var count = totalCount ?? request.itemCount else { return nil }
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
    /// Replaced files go to the Trash (not in test homes: it is the user's).
    public var trashesReplacedFiles = false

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
    /// Errors and warnings of the current run.
    private var runLines: [UUID: [String]] = [:]
    /// Jobs whose current run reached at least one item.
    private var sawItems: Set<UUID> = []
    /// Jobs whose current item really downloaded something (an existing file shows no progress).
    private var sawProgress: Set<UUID> = []
    /// Jobs whose current run reached the end of their list.
    private var sawListEnd: Set<UUID> = []
    /// Items of the current run that failed one after another, for a reason that is not theirs.
    private var failuresInARow: [UUID: Int] = [:]
    /// The item that is being downloaded: errors without an ID are about this one.
    private var itemInWork: [UUID: String] = [:]
    /// The last line of a Python crash (empty: it is still being printed).
    private var crashes: [UUID: String] = [:]
    private var itemSource: [UUID: String] = [:]
    private var lastEmit: [UUID: Date] = [:]
    private var wakeTask: Task<Void, Never>?
    /// The app is quitting: nothing new starts.
    private var stopping = false

    public init(settings: EngineSettings, now: @escaping @Sendable () -> Date = { Date() }) {
        self.settings = settings
        self.now = now
        (events, continuation) = AsyncStream.makeStream(of: EngineEvent.self)
    }

    // MARK: - Queue

    /// `once`: the very same download that is already waiting or running is returned instead.
    @discardableResult
    public func enqueue(_ request: JobRequest, title: String, expectedEntryIDs: [String]? = nil, thumbnailURL: URL? = nil, once: Bool = false) -> UUID {
        if once, let known = order.lazy.compactMap({ self.jobs[$0] }).first(where: {
            !$0.state.isFinished && $0.request.url == request.url && $0.request.format == request.format && $0.request.onlyID == request.onlyID
        }) { return known.id }
        let job = DownloadJob(request: request, title: title, createdAt: now(), expectedEntryIDs: expectedEntryIDs, thumbnailURL: thumbnailURL)
        jobs[job.id] = job
        order.append(job.id)
        emit(job, force: true)
        schedule()
        return job.id
    }

    /// Jobs from a previous launch: running and waiting ones come back paused and marked, so
    /// the app can offer to resume them (SPEC §5); nothing starts on its own.
    public func restore(_ saved: [DownloadJob]) {
        for var job in saved where jobs[job.id] == nil {
            if job.state.isRunning || job.state == .queued {
                job.state = .paused
                job.interrupted = true
            }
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

    /// Everything that runs or waits (menu bar "Pause All").
    public func pauseAll() {
        for id in order where jobs[id].map({ $0.state.isRunning || $0.state == .queued }) == true { pause(id) }
    }

    public func resumeAll() {
        for id in order where jobs[id]?.state == .paused { resume(id) }
    }

    /// Jobs the last launch left unfinished; a rate limit's waiting time still counts.
    public func resumeInterrupted() {
        for id in order {
            guard var job = jobs[id], job.interrupted == true, job.state == .paused else { continue }
            job.state = .queued
            job.interrupted = nil
            if let resumeAt = job.resumeAt, resumeAt <= now() { job.resumeAt = nil }
            store(job, force: true)
        }
        schedule()
    }

    /// "Not now": they stay paused and aren't offered again.
    public func dismissInterrupted() {
        for id in order {
            guard var job = jobs[id], job.interrupted == true else { continue }
            job.interrupted = nil
            store(job, force: true)
        }
    }

    /// Quitting: yt-dlp stops cleanly (partial files stay), and the jobs are offered again at
    /// the next launch. Returns when no process is left.
    public func stopForQuit(within limit: Duration = .seconds(6)) async {
        stopping = true
        for id in order {
            guard var job = jobs[id], job.state.isRunning || job.state == .queued else { continue }
            job.interrupted = true
            jobs[id] = job
            pause(id)
        }
        let clock = ContinuousClock()
        let deadline = clock.now + limit
        while !running.isEmpty, clock.now < deadline { try? await Task.sleep(for: .milliseconds(50)) }
        for handle in running.values { handle.forceStop() }
        let last = clock.now + .seconds(2)
        while !running.isEmpty, clock.now < last { try? await Task.sleep(for: .milliseconds(50)) }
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
        Self.reopenFailures(&job)
        job.diagnosis = nil
        job.hiddenFromQueue = nil
        job.interrupted = nil
        store(job, force: true)
        schedule()
    }

    /// Starts a failed, cancelled or finished job again (new arguments, fresh retries). A
    /// list that ran to its end only gets its failed items.
    public func retry(_ id: UUID) {
        guard var job = jobs[id], running[id] == nil else { return }
        job.retryIDs = Self.failedItems(of: job)
        job.hiddenFromQueue = nil
        job.state = .queued
        job.arguments = []
        job.retries = 0
        job.retryCounts = nil
        job.relaxedFormat = nil
        job.resumeAt = nil
        Self.reopenFailures(&job)
        job.diagnosis = nil
        store(job, force: true)
        schedule()
    }

    /// The failed items, if everything else was settled and the list knows them all. Anything
    /// else runs the whole list: its archive skips what is there.
    private static func failedItems(of job: DownloadJob) -> [String]? {
        guard job.request.kind.isCollection, !job.request.isListOfLists, job.state == .done || (job.state == .failed && job.retryIDs != nil),
              let entries = job.expectedEntryIDs.map(Set.init), !job.failures.isEmpty else { return nil }
        let failed = job.failures.compactMap(\.itemID)
        return failed.count == job.failures.count && entries.isSuperset(of: failed) ? failed : nil
    }

    /// Before another run: items that failed stay listed until there is an answer about them.
    /// Errors about the list itself are asked again anyway.
    private static func reopenFailures(_ job: inout DownloadJob) {
        let entries = job.expectedEntryIDs.map(Set.init), isListOfLists = job.request.isListOfLists
        job.failures.removeAll { failure in
            guard job.request.kind.isCollection, let item = failure.itemID else { return true }
            guard let entries, !entries.contains(item) else { return false }
            return !isListOfLists || failure.diagnosis.extractor?.contains(":") == true
        }
        for index in job.failures.indices { job.failures[index].pending = true }
    }

    /// Retry with something changed first: another folder, Gentle pace … (SPEC §13 buttons).
    public func retry(_ id: UUID, relaxedFormat: Bool = false, changing change: @Sendable (inout JobRequest) -> Void) {
        guard var job = jobs[id], running[id] == nil else { return }
        change(&job.request)
        jobs[id] = job
        retry(id)
        if relaxedFormat { jobs[id]?.relaxedFormat = true }
    }

    /// Tries again in another folder, without downloading again what this job already has.
    public func retry(_ id: UUID, in folder: URL) {
        guard var job = jobs[id], running[id] == nil else { return }
        removeTornCopies(of: job)
        let old = job.request
        job.request = old.moved(to: folder)
        if job.request.usesArchive, job.request.archiveFile != old.archiveFile {
            let here = Set(job.finished.filter { FileManager.default.fileExists(atPath: $0.filepath) }.map(\.id))
            ArchiveFile.copy(from: old.archiveFile, to: job.request.archiveFile, where: here.contains)
        }
        jobs[id] = job
        retry(id)
    }

    /// Waits, then continues at Gentle pace (rate limits).
    public func retryGently(_ id: UUID, after minutes: Int) {
        guard var job = jobs[id], running[id] == nil else { return }
        job.retryIDs = Self.failedItems(of: job)
        job.request.options.pace = .gentle
        job.state = .queued
        Self.reopenFailures(&job)
        job.diagnosis = nil
        job.hiddenFromQueue = nil
        job.resumeAt = minutes > 0 ? now().addingTimeInterval(Double(minutes) * 60) : nil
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
            removeTornCopies(of: job)
            if !settings.keepPartialFiles { removeTempFolder(id) }
            store(job, force: true)
        }
    }

    /// Takes a job off the list with its partial files and log. Files it finished stay in
    /// the Library and on disk; only a job without any is forgotten. A running job is
    /// stopped first and leaves when its process has ended (its slot is released there).
    public func remove(_ id: UUID) {
        if let handle = running[id] {
            removeRequested.insert(id)
            handle.interrupt()
            escalate(id, handle)
            return
        }
        takeOffList(id)
    }

    private func takeOffList(_ id: UUID) {
        guard var job = jobs[id] else { return }
        removeTornCopies(of: job)
        guard !job.finished.isEmpty else { return drop(id) }
        removeTempFolder(id)
        try? FileManager.default.removeItem(at: logFile(for: job))
        logs[id] = nil
        if !job.state.isFinished {
            job.state = .cancelled
            job.finishedAt = now()
        }
        job.fraction = nil
        job.speed = nil
        job.eta = nil
        job.activity = nil
        job.resumeAt = nil
        job.hiddenFromQueue = true
        store(job, force: true)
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
        // Off the queue and nothing left in the Library: nothing to remember.
        if job.finished.isEmpty, job.hiddenFromQueue == true { return drop(id) }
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
        guard !stopping else { return }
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
        job.activity = localized("Starting")
        store(job, force: true)
        keepAwake.begin()
        Task { await self.execute(id, handle: handle) }
    }

    private func execute(_ id: UUID, handle: ProcessHandle) async {
        guard var job = jobs[id], !removeRequested.contains(id) else {
            finish(id, exit: nil, launchFailure: nil)
            return
        }
        runLines[id] = []
        sawItems.remove(id)
        sawListEnd.remove(id)
        failuresInARow[id] = nil
        itemInWork[id] = nil
        crashes[id] = nil
        let temp = partialFolder(of: job)
        job.partialFolder = temp.path
        // "Stop after N" with N done and nothing left to retry.
        if job.retryIDs == nil, let max = job.request.options.filters.maxDownloads, max > 0, job.finished.count >= max {
            jobs[id] = job
            finish(id, exit: ProcessExit(status: 0, signaled: false), launchFailure: nil)
            return
        }
        Self.reopenFailures(&job)
        let arguments: [String]
        do {
            arguments = try runArguments(for: job)
            job.arguments = ArgumentBuilder.redacted(arguments)
        } catch {
            let reason = error == .invalidExtraArguments
                ? localized("The extra yt-dlp arguments can't be read (check the quotes).")
                : localized("Only http(s) links can be downloaded.")
            jobs[id] = job
            finish(id, exit: nil, launchFailure: .own(reason))
            return
        }
        try? FileManager.default.createDirectory(atPath: job.request.destinationFolder, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: temp, withIntermediateDirectories: true)
        removeTornCopies(of: job)
        Placement.removeUnfinishedConversions(in: temp, outputs: ArgumentBuilder.effectiveFormat(for: job.request).finalExtensions(job.request.options))
        if let expected = job.expectedEntryIDs, job.request.usesArchive {
            // What the archive had before this job: its own downloads don't count.
            let own = Set(job.finished.map(\.id))
            let wanted = job.request.options.filters.selectedIDs.map(Set.init)
            job.alreadyInArchive = ArchiveFile.count(of: expected.filter { !own.contains($0) && wanted?.contains($0) != false },
                                                     in: job.request.archiveFile)
        }
        jobs[id] = job
        if logs[id] == nil, let saved = savedLog(for: job) { logs[id] = saved } // runs from earlier launches
        logs[id, default: JobLog()].append("$ " + ArgumentBuilder.commandLine(arguments: job.arguments, tools: settings.tools))

        let (lines, sink) = AsyncStream<String>.makeStream()
        let consumer = Task { for await line in lines { self.apply(line, to: id) } }
        let exit: ProcessExit
        do {
            // Start yt-dlp from its own version folder (behind the tools/yt-dlp symlink), so
            // a tool update during the download can't pull the folder out from under it.
            exit = try await JobRunner.run(executable: URL(filePath: settings.tools.ytDlp).resolvingSymlinksInPath(), arguments: arguments,
                                           environment: JobRunner.environment(for: settings.tools), handle: handle) { sink.yield($0) }
        } catch {
            sink.finish()
            await consumer.value
            finish(id, exit: nil, launchFailure: .own(localized("yt-dlp could not start: \(error.localizedDescription)"), kind: .toolMissing))
            return
        }
        sink.finish()
        await consumer.value
        finish(id, exit: exit, launchFailure: nil)
    }

    /// The command is rebuilt for every run, never reused from an earlier one: the app may
    /// have moved, settings may have changed, and "stop after N" counts only what is left.
    private func builtArguments(for job: DownloadJob) throws(ArgumentBuilderError) -> [String] {
        let context = BuildContext(tools: settings.tools, coverHookExecutable: settings.coverHookExecutable,
                                   tempFolder: partialFolder(of: job).path, hardwareAV1: settings.hardwareAV1, network: settings.network)
        var request = job.request
        if let failed = job.retryIDs {
            request.options.filters.selectedIDs = failed
            request.options.filters.maxDownloads = nil
        } else if let max = request.options.filters.maxDownloads, max > 0, !job.finished.isEmpty {
            request.options.filters.maxDownloads = Swift.max(1, max - job.finished.count)
        }
        let built = try ArgumentBuilder.arguments(for: request, context: context)
        return job.relaxedFormat == true ? ArgumentBuilder.relaxingFormat(built) ?? built : built
    }

    /// What really runs: the same command under a working name of its own (`Placement`).
    private func runArguments(for job: DownloadJob) throws(ArgumentBuilderError) -> [String] {
        guard Placement.applies(to: job.request) else { return try builtArguments(for: job) }
        var job = job
        // yt-dlp can't see what an earlier run finished: it has its final name by now.
        if !job.request.usesArchive {
            job.request.skipIDs = job.finished.filter { FileManager.default.fileExists(atPath: $0.filepath) }.map(\.id)
        }
        // A name that is known anyway doesn't make the working name long.
        if job.request.fileName != nil { job.request.fileName = "Download" }
        return Placement.working(try builtArguments(for: job), job: job.id)
    }

    /// What a run of this job would use right now, with the current network settings ("Copy Command").
    public func arguments(for id: UUID) -> [String]? {
        jobs[id].flatMap { try? builtArguments(for: $0) }
    }

    private func apply(_ line: String, to id: UUID) {
        let event = LineProtocolParser.parse(line)
        // Protocol lines are not log (SPEC §11): one readable line per item instead.
        switch event {
        case let .log(log):
            logs[id, default: JobLog()].append(ArgumentBuilder.redactedLine(line))
            if log.level != .info { runLines[id, default: []].append(line) }
            if line.hasPrefix("Traceback (most recent call last)") {
                crashes[id] = ""
            } else if crashes[id]?.isEmpty == true, line.wholeMatch(of: /[A-Za-z_][\w.]*(?:: .*)?/) != nil {
                crashes[id] = "ERROR: " + line
            }
            if let count = runLines[id]?.count, count > 4_000 { runLines[id]?.removeFirst(count - 3_000) }
        case let .item(item):
            let number = item.playlistIndex.map { "\($0)\(item.entryCount.map { " of \($0)" } ?? ""): " } ?? ""
            logs[id, default: JobLog()].append("[item] \(number)\(item.title ?? "?") (\(item.id ?? "?"))")
        case .progress, .postprocess, .done, .listEnd:
            break
        }
        guard var job = jobs[id] else { return }
        var important = false
        switch event {
        case let .item(item):
            sawItems.insert(id)
            sawProgress.remove(id)
            crashes[id] = nil // it went on
            job.currentIndex = item.playlistIndex ?? (job.currentIndex.map { $0 + 1 } ?? 1)
            job.totalCount = item.entryCount ?? job.totalCount ?? (job.request.kind.isCollection ? job.request.itemCount : 1)
            job.currentTitle = item.title
            job.fraction = 0
            job.speed = nil
            job.eta = nil
            job.activity = nil
            job.state = .downloading
            itemSource[id] = item.webpageURL
            itemInWork[id] = item.id
            important = true
        case let .listEnd(list):
            // The albums of a Releases tab report theirs, too: those are its entries.
            let entries = job.expectedEntryIDs ?? []
            if ![list.id, list.webpageURL].contains(where: { $0.map(entries.contains) ?? false }) { sawListEnd.insert(id) }
            return
        case let .progress(progress):
            sawProgress.insert(id)
            job.fraction = progress.fraction
            job.speed = progress.speed
            job.eta = progress.eta
            // The cover is prepared before the download: from here on it is downloading.
            if job.state == .processing, progress.status != .finished {
                job.state = .downloading
                job.activity = nil
                important = true
            }
        case let .postprocess(step):
            guard step.status == .started else { break }
            job.activity = step.activity
            job.state = .processing
            important = true
        case let .done(done):
            let format = ArgumentBuilder.effectiveFormat(for: job.request)
            let verdict = done.quality(for: format)
            failuresInARow[id] = nil
            itemInWork[id] = nil
            job.failures.removeAll { $0.itemID != nil && $0.itemID == done.id }
            var filepath = done.filepath ?? ""
            if !filepath.isEmpty { filepath = place(filepath, itemID: done.id, page: itemSource[id], of: job) }
            if filepath == job.request.replaces { job.request.keepOldFile() } // done, once
            logs[id, default: JobLog()].append("[done] \(filepath.isEmpty ? "?" : filepath)")
            job.fraction = nil
            job.activity = nil
            if !Placement.applies(to: job.request), !sawProgress.contains(id), let itemID = done.id,
               let owner = otherOwner(of: filepath, than: itemID, format: job.request.format) {
                // yt-dlp found a file with this name and kept it: nothing new was downloaded.
                job.failures.append(ItemFailure(itemID: itemID, diagnosis: .own(
                    localized("“\(URL(filePath: filepath).lastPathComponent)” already belongs to “\(owner)”. Turn on “Add the video ID” to keep both."))))
                important = true
                break
            }
            let item = FinishedItem(id: done.id ?? UUID().uuidString, title: done.title ?? job.currentTitle ?? job.title,
                                    filepath: filepath, ext: done.ext, sourceAudioCodec: done.acodec,
                                    badge: verdict.badge, isReencode: verdict.isReencode, playable: nil,
                                    page: itemSource[id], size: Self.size(of: filepath), finishedAt: now())
            // Downloaded again: the newer entry is the one that counts, also if the old file is gone.
            job.finished.removeAll { old in old.filepath == filepath || (old.id == item.id && !FileManager.default.fileExists(atPath: old.filepath)) }
            job.finished.append(item)
            if !filepath.isEmpty {
                let path = filepath
                WhereFroms.set([itemSource[id] ?? job.request.url.absoluteString], on: path)
                let ffprobe = settings.tools.ffprobe
                Task {
                    guard let tags = try? await MediaInfo.inspect(URL(filePath: path), ffprobe: ffprobe)?.tags else { return }
                    self.setTags(tags, item: item.id, filepath: path, in: id)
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
            let item = diagnosis.itemID ?? itemInWork.removeValue(forKey: id)
            // The newest word about an item counts.
            job.failures.removeAll { $0.itemID != nil && $0.itemID == item }
            if diagnosis.countsAsSkipped {
                // A resumed run meets the same private video again: count it once.
                if let item {
                    if !(job.skippedIDs ?? []).contains(item) {
                        job.skippedIDs = (job.skippedIDs ?? []) + [item]
                        job.skipped += 1
                    }
                } else {
                    job.skipped += 1
                }
            } else {
                job.failures.append(ItemFailure(itemID: item, diagnosis: diagnosis))
                failuresInARow[id] = diagnosis.kind.stopsEverything ? (failuresInARow[id] ?? 0) + 1 : nil
            }
            important = true
        }
        store(job, force: important)
    }

    /// The title of a different download that already owns this file.
    private func otherOwner(of filepath: String, than itemID: String, format: OutputFormat) -> String? {
        guard !filepath.isEmpty else { return nil }
        for job in jobs.values {
            if let item = job.finished.first(where: { $0.filepath == filepath }), item.id != itemID || job.request.format != format {
                return item.title
            }
        }
        return nil
    }

    /// The finished file's final place (see `Placement`).
    private func place(_ file: String, itemID: String?, page: String?, of job: DownloadJob) -> String {
        // Only the item that was asked for may replace the old file, and only that very file.
        let mayReplace = job.request.replacesID == nil || job.request.replacesID == itemID
        let replacing = job.request.replaces.flatMap { old in
            mayReplace && job.request.replacesStamp != nil && FileStamp(path: old) == job.request.replacesStamp ? old : nil
        }
        return Placement.place(file, marker: Placement.marker(for: job.id), named: job.request.fileName, replacing: replacing,
                               trashing: settings.trashesReplacedFiles) { taken in
            var endings: [String] = []
            // The same item as another preset: say which one this is.
            let owner = self.jobs.values.first { $0.finished.contains { $0.filepath == taken } }
            if let owner, let item = owner.finished.first(where: { $0.filepath == taken }), owner.request.format != job.request.format,
               item.id == itemID || (page != nil && item.page == page) {
                endings.append(" (\(job.request.format.nameLabel(job.request.options)))")
            }
            if let itemID, !itemID.isEmpty, itemID.count <= 40 { endings.append(" [\(itemID.replacingOccurrences(of: "/", with: "⧸"))]") }
            return endings
        }
    }

    /// A list's finished files that a killed run left under their working names: the archive
    /// keeps yt-dlp from downloading them again, so this is what gives them their names.
    private func adoptLeftovers(in job: inout DownloadJob) {
        guard job.request.usesArchive, Placement.applies(to: job.request) else { return }
        let left = Placement.leftovers(in: job.request.destinationFolder, marker: Placement.marker(for: job.id),
                                       ids: ArchiveFile.ids(in: job.request.archiveFile), nested: job.request.kind == .artistReleases)
        for (file, itemID) in left {
            let path = place(file, itemID: itemID, page: nil, of: job)
            guard path != file else { continue }
            let name = URL(filePath: path)
            job.finished.append(FinishedItem(id: itemID, title: name.deletingPathExtension().lastPathComponent, filepath: path,
                                             ext: name.pathExtension, isReencode: false, size: Self.size(of: path), finishedAt: now()))
        }
    }

    private func setPlayable(_ playable: Bool, item: String, filepath: String, in id: UUID) {
        guard var job = jobs[id], let index = job.finished.firstIndex(where: { $0.id == item && $0.filepath == filepath }) else { return }
        job.finished[index].playable = playable
        store(job, force: true)
    }

    private func setTags(_ tags: [String: String], item: String, filepath: String, in id: UUID) {
        guard var job = jobs[id], let index = job.finished.firstIndex(where: { $0.id == item && $0.filepath == filepath }) else { return }
        job.finished[index].artist = tags["artist"]
        job.finished[index].tagTitle = tags["title"]
        job.finished[index].tags = tags.filter { ["album", "album_artist", "track"].contains($0.key) }
        store(job, force: true)
    }

    private static func size(of path: String?) -> Int64? {
        guard let path, let attributes = try? FileManager.default.attributesOfItem(atPath: path) else { return nil }
        return (attributes[.size] as? NSNumber)?.int64Value
    }

    private func finish(_ id: UUID, exit: ProcessExit?, launchFailure: Diagnosis?) {
        if running.removeValue(forKey: id) != nil { keepAwake.end() }
        itemSource[id] = nil
        itemInWork[id] = nil
        let lines = runLines.removeValue(forKey: id) ?? []
        let reachedEnd = sawListEnd.remove(id) != nil
        let stoppedByOneReason = (failuresInARow.removeValue(forKey: id) ?? 0) >= 2
        let crash = crashes.removeValue(forKey: id).flatMap { ErrorInterpreter.diagnose(line: $0) }
        if let job = jobs[id] { removeTornCopies(of: job) }
        if removeRequested.remove(id) != nil || jobs[id] == nil {
            pauseRequested.remove(id)
            cancelRequested.remove(id)
            takeOffList(id)
            schedule()
            return
        }
        guard var job = jobs[id] else { return }
        adoptLeftovers(in: &job)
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
            if job.request.kind.isCollection, !sawItems.contains(id), job.finished.isEmpty, job.alreadyInArchive == 0,
               job.expectedEntryIDs?.isEmpty ?? true {
                // yt-dlp ends "successfully" on an empty list (e.g. a "Topic" channel's uploads).
                job.state = .failed
                job.diagnosis = .own(localized("Nothing to download: this list is empty."))
            } else if !job.request.usesArchive, !sawItems.contains(id), job.finished.isEmpty, job.skipped == 0, job.failures.isEmpty {
                job.state = .failed
                job.diagnosis = .own(job.request.onlyID == nil
                    ? localized("Nothing to download: nothing on this page matches.")
                    : localized("Nothing to download: this page doesn't offer this item any more."))
            } else {
                job.state = .done
                job.diagnosis = job.failures.isEmpty ? nil : ErrorInterpreter.diagnose(lines: lines)
            }
            removeTempFolder(id)
        } else {
            let errors = lines.filter { LogLine($0).level == .error }
            let isList = job.request.kind.isCollection || job.request.kind == .search
            // Killed, or a crash of its own: whatever it did say before isn't the reason.
            let stopped = exit?.signaled == true || errors.isEmpty || (crash != nil && isList && !reachedEnd)
            let reason = crash.flatMap { $0.kind == .other ? nil : $0 } ?? ErrorInterpreter.diagnose(lines: lines)
            let isCause = reason.map { $0.kind.stopsEverything || $0.kind == .nameTooLong } ?? false
            let diagnosis = !stopped || isCause ? reason
                : .own(localized("yt-dlp stopped unexpectedly. Try again; if it keeps happening, the log says more."))
            job.diagnosis = diagnosis
            let onlySkips = errors.allSatisfy { ErrorInterpreter.diagnose(line: $0)?.countsAsSkipped == true }
            if !stopped, isList, reachedEnd, onlySkips {
                // Private or upcoming items only: the list itself went fine.
                job.state = .done
                job.finishedAt = now()
                removeTempFolder(id)
            } else if !retryIfUseful(&job, diagnosis) {
                // A list that ran to its end is done, with its problems listed.
                let isDone = !stopped && !job.finished.isEmpty && (isList ? reachedEnd && !stoppedByOneReason : true)
                job.state = isDone ? .done : .failed
                job.finishedAt = now()
            }
        }
        // Heard nothing about an item that failed before, although the whole list ran: it isn't there any more.
        if reachedEnd || exit?.status == 0, job.state == .done, job.retryIDs == nil, sawItems.contains(id) { job.failures.removeAll { $0.pending == true } }
        if job.state == .done { job.diagnosis = job.failures.isEmpty ? nil : job.diagnosis ?? job.failures.last?.diagnosis }
        if job.state.isFinished {
            for index in job.failures.indices { job.failures[index].pending = nil }
            if job.state != .failed { job.retryIDs = nil }
        }
        store(job, force: true)
        // From here on the log is read from its file, if anybody asks for it.
        if saveLog(id), job.state.isFinished { logs[id] = nil }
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
        case .nameTooLong where used < 2:
            job.request.shorterNames = (job.request.shorterNames ?? 0) + 1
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
        Self.reopenFailures(&job)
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

    /// The job keeps the partial folder it started with. Only a folder named after the job
    /// is ever used or deleted, whatever the saved job says.
    private func partialFolder(of job: DownloadJob) -> URL {
        if let saved = job.partialFolder.map({ URL(filePath: $0, directoryHint: .isDirectory) }),
           saved.lastPathComponent == job.id.uuidString, FileManager.default.fileExists(atPath: saved.path) {
            return saved
        }
        return settings.paths.partialFolder(forJob: job.id)
    }

    /// Half a copy to another disk must not stay in the user's folder, whatever becomes of the job.
    private func removeTornCopies(of job: DownloadJob) {
        Placement.removeTornCopies(in: job.request.destinationFolder, partial: partialFolder(of: job), marker: Placement.marker(for: job.id))
    }

    private func removeTempFolder(_ id: UUID) {
        if let job = jobs[id] { try? FileManager.default.removeItem(at: partialFolder(of: job)) }
        try? FileManager.default.removeItem(at: settings.paths.partialFolder(forJob: id))
    }

    // MARK: - Log files

    /// One file per job, written after every run and deleted with the job.
    private func logFile(for job: DownloadJob) -> URL {
        settings.paths.logs.appending(path: job.logFileName)
    }

    @discardableResult
    private func saveLog(_ id: UUID) -> Bool {
        guard let job = jobs[id], let log = logs[id] else { return false }
        try? FileManager.default.createDirectory(at: settings.paths.logs, withIntermediateDirectories: true)
        return (try? Data((log.text + "\n").utf8).write(to: logFile(for: job), options: .atomic)) != nil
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

    /// Adds another archive's entries, keeping what is there.
    static func copy(from old: String, to new: String, where isWanted: (String) -> Bool) {
        let known = ids(in: new)
        let lines = ((try? String(contentsOfFile: old, encoding: .utf8)) ?? "").split(whereSeparator: \.isNewline).filter { line in
            line.split(separator: " ", maxSplits: 1).last.map { isWanted(String($0)) && !known.contains(String($0)) } ?? false
        }
        guard !lines.isEmpty else { return }
        let existing = (try? String(contentsOfFile: new, encoding: .utf8)) ?? ""
        let text = existing + (existing.isEmpty || existing.hasSuffix("\n") ? "" : "\n") + lines.joined(separator: "\n") + "\n"
        try? FileManager.default.createDirectory(atPath: (new as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        try? Data(text.utf8).write(to: URL(filePath: new), options: .atomic)
    }

    public static func count(of ids: [String], in path: String) -> Int {
        let archived = Self.ids(in: path)
        return ids.filter(archived.contains).count
    }
}
