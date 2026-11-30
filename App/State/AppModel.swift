import AppKit
import CratediggerKit
import Foundation
import Observation

enum SidebarItem: String, Hashable, CaseIterable, Identifiable {
    case downloads, library, subscriptions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .downloads: "Downloads"
        case .library: "Library"
        case .subscriptions: "Subscriptions"
        }
    }

    var symbol: String {
        switch self {
        case .downloads: "arrow.down.circle"
        case .library: "music.note.list"
        case .subscriptions: "arrow.triangle.2.circlepath"
        }
    }
}

/// Questions the window asks before acting.
enum AppAlert: Identifiable {
    case downloadedBefore(Date, JobRequest, ProbeResult?)
    case lowDiskSpace(needed: Int64, available: Int64, JobRequest, ProbeResult?)
    case message(String, String)

    var id: String {
        switch self {
        case let .downloadedBefore(date, request, _): "again-\(request.url.absoluteString)-\(date.timeIntervalSince1970)"
        case let .lowDiskSpace(needed, _, request, _): "disk-\(request.url.absoluteString)-\(needed)"
        case let .message(title, _): "message-\(title)"
        }
    }
}

/// The app's state: the engine, the queue/history and the window's selection.
/// Everything here runs on the main actor; the engine is an actor of its own.
@Observable
final class AppModel {
    /// The standard folders (CRATEDIGGER_HOME in tests) before the user's choices.
    let basePaths: AppPaths
    private(set) var paths: AppPaths
    let tools: ToolsModel
    let settings: AppSettings
    let field = SmartFieldModel()
    let store: JobStore
    private(set) var engine: DownloadEngine
    private(set) var probe: ProbeService
    private(set) var jobs: [DownloadJob] = []
    var selection: SidebarItem? = .downloads
    /// A job to scroll to and highlight (duplicate links focus their job).
    var highlightedJob: UUID?
    var alert: AppAlert?
    /// Job whose log sheet is open.
    var logJob: DownloadJob?
    private var started = false
    private var saveScheduled = false

    init(tools: ToolsModel, settings: AppSettings, paths: AppPaths = .standard()) {
        basePaths = paths
        self.paths = settings.paths(paths)
        self.tools = tools
        self.settings = settings
        store = JobStore.standard(paths)
        engine = DownloadEngine(settings: Self.engineSettings(tools.toolPaths, settings.paths(paths), settings))
        probe = ProbeService(tools: tools.toolPaths, network: settings.network)
    }

    static func engineSettings(_ tools: ToolPaths, _ paths: AppPaths, _ settings: AppSettings) -> EngineSettings {
        EngineSettings(tools: tools, paths: paths,
                       coverHookExecutable: Bundle.main.executablePath ?? "/Applications/Cratedigger.app/Contents/MacOS/Cratedigger",
                       parallelJobs: settings.parallelJobs, network: settings.network, keepPartialFiles: settings.keepPartialFiles)
    }

    var buildContext: BuildContext {
        BuildContext(tools: tools.toolPaths, coverHookExecutable: Bundle.main.executablePath ?? "", tempFolder: paths.caches.path,
                     hardwareAV1: Capabilities.hardwareAV1)
    }

    /// Queued and running jobs (the sidebar badge).
    var activeCount: Int { jobs.filter { !$0.state.isFinished && $0.state != .paused }.count }
    var readyToDownload: Bool { tools.allRunning && !tools.isInstalling }

    // MARK: - Launch

    func launch() {
        guard !started else { return }
        started = true
        field.app = self
        observeConfiguration()
        let events = engine.events
        Task { for await event in events { self.apply(event) } }
        Task {
            let saved = await store.load()
            await engine.restore(saved)
            DemoOptions.applyLaunchState(to: self)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
    }

    /// Settings and the tools location reach the engine and probe at once, with or without
    /// a main window (the Settings window can be open on its own).
    private func observeConfiguration() {
        withObservationTracking {
            _ = settings.revision
            _ = tools.location
        } onChange: { [weak self] in
            // Called before the change lands: apply it on the next turn, then watch again.
            Task { @MainActor [weak self] in
                guard let self else { return }
                configurationChanged()
                observeConfiguration()
            }
        }
    }

    /// Tools, folders or network settings changed: new jobs and probes use them.
    func configurationChanged() {
        paths = settings.paths(basePaths)
        let engineSettings = Self.engineSettings(tools.toolPaths, paths, settings)
        let engine = engine
        Task { await engine.update(engineSettings) }
        probe = ProbeService(tools: tools.toolPaths, network: settings.network)
    }

    // MARK: - Queue

    /// Adds a planned job after the duplicate and disk-space checks (SPEC §5).
    func enqueue(_ request: JobRequest, probe result: ProbeResult?, title fallbackTitle: String? = nil, skipChecks: Bool = false) {
        if !skipChecks {
            switch DuplicateCheck.check(request.url, format: request.format, in: jobs) {
            case let .inQueue(id):
                selection = .downloads
                highlightedJob = id
                return
            case let .downloaded(_, date):
                alert = .downloadedBefore(date, request, result)
                return
            case .none:
                break
            }
            if let needed = estimatedSize(request, result),
               let available = DiskSpace.available(at: URL(filePath: request.destinationFolder)),
               Double(available) < Double(needed) * 1.1 {
                alert = .lowDiskSpace(needed: needed, available: available, request, result)
                return
            }
        }
        var entryIDs: [String]?
        if case let .collection(collection)? = result { entryIDs = collection.entries.map(\.id) }
        let engine = engine
        Task {
            // A channel's tab title ("… - Videos") is just the channel's name in the queue.
            let title = result.map { request.kind.isCollection ? FolderNaming.stripTabSuffix($0.title) : $0.title }
                ?? fallbackTitle ?? request.url.absoluteString
            let id = await engine.enqueue(request, title: title,
                                          expectedEntryIDs: entryIDs, thumbnailURL: result?.thumbnailURL)
            highlightedJob = id
        }
        selection = .downloads
    }

    /// Duration × bitrate of what will download (SPEC §5 "estimate size").
    func estimatedSize(_ request: JobRequest, _ result: ProbeResult?) -> Int64? {
        switch result {
        case let .item(item)?:
            return item.filesize ?? item.duration.map { DiskSpace.estimate(duration: $0, format: request.format, sourceBitrateKbps: item.abr) }
        case let .collection(collection)?:
            let known = collection.entries.compactMap(\.duration)
            let average = known.isEmpty ? 240 : known.reduce(0, +) / Double(known.count)
            var count = Double(collection.entryCount)
            if let max = request.options.filters.maxDownloads, max > 0 { count = min(count, Double(max)) }
            return DiskSpace.estimate(duration: average * count, format: request.format)
        case nil:
            return nil
        }
    }

    // MARK: - Library

    /// Downloads a finished file's source again with another preset (SPEC §14 Library).
    func downloadAgain(_ row: LibraryEntry, as format: OutputFormat) {
        guard let job = jobs.first(where: { $0.id == row.jobID }),
              let source = job.finished.first(where: { $0.filepath == row.file.path })?.redownloadURL(in: job) else {
            alert = .message("Can't download this again", "The link this file came from isn't known any more.")
            return
        }
        let classification = URLClassifier.classify(url: source)
        var request = JobPlanner.request(for: classification, probe: nil, format: format,
                                         options: settings.options(for: format.mode), paths: paths)
        if format.mode == job.request.format.mode { request.destinationFolder = job.request.destinationFolder }
        enqueue(request, probe: nil, title: row.title, skipChecks: true)
    }

    /// Each file's own page (a channel job's link would be the whole channel).
    func copyLinks(_ rows: [LibraryEntry]) {
        let links = rows.compactMap { row -> String? in
            guard let job = jobs.first(where: { $0.id == row.jobID }) else { return nil }
            let item = job.finished.first { $0.filepath == row.file.path }
            return item?.redownloadURL(in: job)?.absoluteString ?? job.request.url.absoluteString
        }
        if !links.isEmpty { copy(links.joined(separator: "\n")) }
    }

    /// Removes rows from the Library; the files stay where they are.
    func forget(_ rows: [LibraryEntry]) {
        let engine = engine
        let byJob = Dictionary(grouping: rows, by: \.jobID)
        Task { for (id, rows) in byJob { await engine.forget(files: Set(rows.map(\.file.path)), in: id) } }
    }

    /// Moves the files to the Trash (recoverable) and removes them from the Library.
    func trash(_ rows: [LibraryEntry]) {
        var moved: [LibraryEntry] = []
        var problems: [String] = []
        for row in rows {
            do {
                try FileManager.default.trashItem(at: row.file, resultingItemURL: nil)
                moved.append(row)
            } catch {
                problems.append(row.file.lastPathComponent)
            }
        }
        forget(moved)
        if !problems.isEmpty { alert = .message("Some files couldn't be moved to the Trash", problems.joined(separator: "\n")) }
    }

    func pause(_ job: DownloadJob) { let engine = engine; Task { await engine.pause(job.id) } }
    func resume(_ job: DownloadJob) { let engine = engine; Task { await engine.resume(job.id) } }
    func cancel(_ job: DownloadJob) { let engine = engine; Task { await engine.cancel(job.id) } }
    func retry(_ job: DownloadJob) { let engine = engine; Task { await engine.retry(job.id) } }
    func remove(_ job: DownloadJob) { let engine = engine; Task { await engine.remove(job.id) } }

    func clearFinished() {
        let engine = engine
        let finished = jobs.filter { $0.state.isFinished && !Calendar.current.isDateInToday($0.finishedAt ?? .distantPast) }
        Task { for job in finished { await engine.remove(job.id) } }
    }

    func showLog(_ job: DownloadJob) { logJob = job }

    func log(for job: DownloadJob) async -> String {
        await engine.log(for: job.id)?.text ?? "(No output yet.)"
    }

    func commandLine(for job: DownloadJob) -> String {
        var arguments = job.arguments
        if arguments.isEmpty {
            let context = BuildContext(tools: tools.toolPaths, coverHookExecutable: Bundle.main.executablePath ?? "",
                                       tempFolder: paths.partialFolder(forJob: job.id).path, hardwareAV1: Capabilities.hardwareAV1)
            arguments = (try? ArgumentBuilder.arguments(for: job.request, context: context)) ?? []
        }
        return ArgumentBuilder.commandLine(arguments: arguments, tools: tools.toolPaths)
    }

    /// Settings ▸ Advanced ▸ Reset: every preference back to its default, right away.
    func resetAllSettings() {
        settings.reset()
        field.resetPresets()
        tools.resetPreferences()
    }

    /// Settings ▸ Advanced: one log file per job in the list.
    func openLogsFolder() {
        try? FileManager.default.createDirectory(at: paths.logs, withIntermediateDirectories: true)
        NSWorkspace.shared.open(paths.logs)
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func reveal(_ job: DownloadJob) {
        let files = job.finished.map { URL(filePath: $0.filepath) }.filter { FileManager.default.fileExists(atPath: $0.path) }
        if files.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: job.request.destinationFolder)])
        } else {
            NSWorkspace.shared.activateFileViewerSelecting(files)
        }
    }

    // MARK: - Engine events and saving

    private func apply(_ event: EngineEvent) {
        switch event {
        case let .updated(job):
            if let index = jobs.firstIndex(where: { $0.id == job.id }) {
                jobs[index] = job
            } else {
                jobs.append(job)
            }
        case let .removed(id):
            jobs.removeAll { $0.id == id }
        }
        scheduleSave()
    }

    /// Saves at most every 2 s while jobs change, and once more on quit.
    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            saveScheduled = false
            try? await store.save(jobs)
        }
    }

    func saveNow() {
        try? JobStore.write(jobs, to: store.file)
    }
}
