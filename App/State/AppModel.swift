import AppKit
import CratediggerKit
import Foundation
import Observation

enum SidebarItem: String, Hashable, CaseIterable, Identifiable {
    case downloads, library, subscriptions

    var id: String { rawValue }

    var title: String {
        switch self {
        case .downloads: localized("Downloads")
        case .library: localized("Library")
        case .subscriptions: localized("Subscriptions")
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

enum SettingsPane: String, Hashable {
    case general, music, video, network, tools, advanced
}

/// A question or message for the main window; several wait in line.
struct AppAlert: Identifiable {
    struct Choice {
        let title: String
        var isDestructive = false
    }

    let id = UUID()
    let title: String
    let message: String
    var choices: [Choice] = []
    var dismissTitle = localized("OK")
    /// The chosen index, or nil for Cancel/OK.
    var answer: (Int?) -> Void = { _ in }
}

/// What came of a link from the menu bar or the hotkey.
struct QuickAnswer: Equatable {
    var title: String
    var body = ""
    var isProblem = false
}

/// The app's state: the engine, the queue/history and the window's selection.
/// Everything here runs on the main actor; the engine is an actor of its own.
@Observable
final class AppModel: SmartFieldHost {
    /// The standard folders (CRATEDIGGER_HOME in tests) before the user's choices.
    let basePaths: AppPaths
    private(set) var paths: AppPaths
    let tools: ToolsModel
    let settings: AppSettings
    let field = SmartField(defaults: .app)
    let store: JobStore
    private(set) var engine: DownloadEngine
    private(set) var probeService: ProbeService
    private(set) var jobs: [DownloadJob] = []
    /// Every finished file, newest description first; rebuilt only when files change.
    private(set) var library: [LibraryEntry] = []
    /// Library files that aren't where they were saved.
    private(set) var missingFiles: Set<String> = []
    /// The queue in numbers (menu bar, Dock, badge).
    private(set) var summary = QueueSummary([])
    /// Links from the menu bar or the hotkey that are being looked at.
    private(set) var quickAdds = 0
    /// What came of the last one, for a while (menu bar panel).
    private(set) var quickAnswer: QuickAnswer?
    // What the app delegate does with news.
    @ObservationIgnored var notify: (DownloadNotice) -> Void = { _ in }
    @ObservationIgnored var tell: (QuickAnswer) -> Void = { _ in }
    @ObservationIgnored var summaryChanged: (QueueSummary) -> Void = { _ in }
    /// Opens the main window's scene (SwiftUI's `openWindow`).
    @ObservationIgnored var openMainWindow: (() -> Void)?
    private var offeredResume = false
    private var isQuitting = false
    var selection: SidebarItem? = .downloads
    var settingsPane = DemoOptions.settingsTab.flatMap(SettingsPane.init(rawValue:)) ?? .general
    var showsFinishedToday = true
    /// ⌘L: the link field takes the keyboard.
    private(set) var fieldFocusRequest = 0
    /// ⌘F: the Library's search field does, once it is there.
    var wantsSearchFocus = false
    /// A job to scroll to and select (duplicate links focus their job).
    var highlightedJob: UUID?
    private(set) var alert: AppAlert?
    /// Job whose log sheet is open.
    var logJob: DownloadJob?
    private var waitingAlerts: [AppAlert] = []
    private var alertChoice: Int?
    private var started = false
    private var saveScheduled = false
    /// The saved list has been read: only now may it be written again.
    private(set) var listLoaded = false
    private var mayWriteList = true
    /// Saved jobs this version can't read: written back unchanged.
    private var unreadableJobs: [Data] = []

    init(tools: ToolsModel, settings: AppSettings, paths: AppPaths = .standard()) {
        basePaths = paths
        self.paths = settings.paths(paths)
        self.tools = tools
        self.settings = settings
        store = JobStore.standard(paths)
        engine = DownloadEngine(settings: Self.engineSettings(tools.toolPaths, settings.paths(paths), settings))
        probeService = ProbeService(tools: tools.toolPaths, network: settings.network)
        field.host = self
    }

    static func engineSettings(_ tools: ToolPaths, _ paths: AppPaths, _ settings: AppSettings) -> EngineSettings {
        var engine = EngineSettings(tools: tools, paths: paths,
                                    coverHookExecutable: Bundle.main.executablePath ?? "/Applications/Cratedigger.app/Contents/MacOS/Cratedigger",
                                    parallelJobs: settings.parallelJobs, network: settings.network, keepPartialFiles: settings.keepPartialFiles)
        engine.trashesReplacedFiles = (ProcessInfo.processInfo.environment["CRATEDIGGER_HOME"] ?? "").isEmpty
        return engine
    }

    var buildContext: BuildContext {
        BuildContext(tools: tools.toolPaths, coverHookExecutable: Bundle.main.executablePath ?? "", tempFolder: paths.partialFiles.path,
                     hardwareAV1: Capabilities.hardwareAV1, network: settings.network)
    }

    /// Queued and running jobs (the sidebar badge).
    var activeCount: Int { summary.active }
    /// Jobs the last launch left unfinished.
    var interruptedCount: Int { jobs.count { $0.interrupted == true && $0.state == .paused } }
    var readyToDownload: Bool { tools.allRunning && !tools.isInstalling }

    // MARK: - Launch

    func launch() {
        guard !started else { return }
        started = true
        configurationChanged()
        observeConfiguration()
        let events = engine.events
        Task { for await event in events { self.apply(event) } }
        Task {
            let loaded = await store.load()
            unreadableJobs = loaded.unreadable
            let known = Set(jobs.map(\.id))
            jobs = loaded.jobs.filter { !known.contains($0.id) } + jobs
            listLoaded = true
            mayWriteList = !loaded.isLocked
            await engine.restore(loaded.jobs)
            jobs = await engine.allJobs()
            library = LibraryEntry.all(in: jobs)
            updateSummary()
            offerToResume()
            if loaded.isLocked {
                say(localized("The list of downloads can't be read"),
                    localized("Cratedigger leaves it alone and won't save changes to the list this time. Check who may read and write “\(store.file.path)”."))
            } else if let damaged = loaded.damagedFile {
                say(localized("The list of downloads was damaged"),
                    loaded.jobs.isEmpty
                        ? localized("Cratedigger starts with an empty list. Your files are still there. The damaged list was kept as “\(damaged.lastPathComponent)”.")
                        : localized("The last good list was restored. The damaged one was kept as “\(damaged.lastPathComponent)”."))
            }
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
        if probeService.tools != tools.toolPaths || probeService.network != settings.network {
            probeService = ProbeService(tools: tools.toolPaths, network: settings.network)
        }
    }

    // MARK: - Windows, menu bar, quitting

    var isMainWindowOpen: Bool { NSApp.windows.contains { $0.isMainDownloadsWindow && ($0.isVisible || $0.isMiniaturized) } }

    func showMainWindow() {
        NSApp.setActivationPolicy(.regular)
        if let window = NSApp.windows.first(where: { $0.isMainDownloadsWindow && ($0.isVisible || $0.isMiniaturized) }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
        NSApp.activate()
    }

    func focusField() {
        selection = .downloads
        showMainWindow()
        fieldFocusRequest += 1
    }

    func findInLibrary() {
        selection = .library
        showMainWindow()
        wantsSearchFocus = true
    }

    /// SPEC §5: what didn't finish last time is offered, once a window is there to ask in
    /// (the menu bar panel offers it too).
    func offerToResume() {
        let count = interruptedCount
        guard listLoaded, !offeredResume, count > 0, isMainWindowOpen, !DemoOptions.skipsResumeOffer else { return }
        offeredResume = true
        Task {
            let answer = await ask(count == 1 ? localized("Continue the unfinished download?") : localized("Continue \(count) unfinished downloads?"),
                                   count == 1 ? localized("It was running when Cratedigger ended last time and continues where it stopped.")
                                       : localized("They were running when Cratedigger ended last time and continue where they stopped."),
                                   [.init(title: localized("Continue"))], dismissTitle: localized("Not Now"))
            if answer == 0 { resumeInterrupted() } else { dismissInterrupted() }
        }
    }

    func resumeInterrupted() { let engine = engine; Task { await engine.resumeInterrupted() } }
    func dismissInterrupted() { let engine = engine; Task { await engine.dismissInterrupted() } }
    func pauseAll() { let engine = engine; Task { await engine.pauseAll() } }
    func resumeAll() { let engine = engine; Task { await engine.resumeAll() } }

    /// Quitting: what stops every download cleanly and saves the list, off the main thread.
    /// From here on nothing else writes the list.
    func stopForQuit() -> @Sendable () async -> Void {
        isQuitting = true
        let (engine, file, unreadable, mayWrite) = (engine, store.file, unreadableJobs, listLoaded && mayWriteList)
        return {
            await engine.stopForQuit()
            if mayWrite { try? JobStore.write(await engine.allJobs(), keeping: unreadable, to: file) }
        }
    }

    /// Menu bar and hotkey: the user just asked for the clipboard's link.
    func downloadClipboard(as format: OutputFormat? = nil) {
        let pasteboard = NSPasteboard.general
        let urls = (pasteboard.readObjects(forClasses: [NSURL.self], options: nil) as? [URL] ?? []).filter { !$0.isFileURL }.map(\.absoluteString)
        quickAdd(urls.isEmpty ? pasteboard.string(forType: .string) ?? "" : urls.joined(separator: " "), format: format)
    }

    /// Reads the links, queues them and says what happened (notification, menu bar panel).
    /// Several can be under way at once: no link is dropped because another one takes long.
    func quickAdd(_ text: String, format: OutputFormat? = nil) {
        guard readyToDownload else {
            answer(QuickAnswer(title: localized("Cratedigger isn't ready yet"), body: localized("Open it to set up the helper tools."), isProblem: true))
            return
        }
        quickAdds += 1
        Task {
            let (planned, unreadable) = await field.planQuickly(text, format: format)
            quickAdds -= 1
            let titles = planned.map(\.title).joined(separator: ", ")
            let known = Intake.review(planned, jobs: jobs)
            if planned.isEmpty, unreadable.isEmpty {
                answer(QuickAnswer(title: localized("No link found"), body: localized("Copy a link from your browser first."), isProblem: true))
            } else if !planned.isEmpty, known.ready.isEmpty, known.again.isEmpty {
                answer(QuickAnswer(title: localized("Already in the queue"), body: titles))
            } else if !planned.isEmpty, await add(planned) {
                answer(QuickAnswer(title: planned.count == 1 ? localized("Download added") : localized("\(planned.count) downloads added"), body: titles))
            }
            for item in unreadable {
                answer(QuickAnswer(title: localized("Couldn't read the link"), body: "\(item.diagnosis.message)\n\(item.url.absoluteString)", isProblem: true))
            }
        }
    }

    private func answer(_ answer: QuickAnswer) {
        quickAnswer = answer
        tell(answer)
        Task {
            try? await Task.sleep(for: .seconds(90))
            if quickAnswer == answer { quickAnswer = nil }
        }
    }

    // MARK: - Questions

    func say(_ title: String, _ message: String) {
        show(AppAlert(title: title, message: message))
    }

    /// The index of the chosen answer, or nil for Cancel.
    func ask(_ title: String, _ message: String, _ choices: [AppAlert.Choice], dismissTitle: String = localized("Cancel")) async -> Int? {
        await withCheckedContinuation { continuation in
            show(AppAlert(title: title, message: message, choices: choices, dismissTitle: dismissTitle) { continuation.resume(returning: $0) })
        }
    }

    private func show(_ next: AppAlert) {
        // Asked from the menu bar or the hotkey: the question needs a window.
        if started, !isMainWindowOpen { showMainWindow() }
        if alert == nil, waitingAlerts.isEmpty { alert = next } else { waitingAlerts.append(next) }
    }

    func chooseInAlert(_ index: Int) { alertChoice = index }

    /// The alert went away: answer it, then show the next one.
    func alertDismissed() {
        guard let done = alert else { return }
        let choice = alertChoice
        alertChoice = nil
        alert = nil
        done.answer(choice)
        guard !waitingAlerts.isEmpty else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(350)) // one alert has to be gone before the next
            if alert == nil, !waitingAlerts.isEmpty { alert = waitingAlerts.removeFirst() }
        }
    }

    // MARK: - Smart field

    func defaultOptions(for mode: MediaMode) -> DownloadOptions { settings.options(for: mode) }

    func selectionArguments(for request: JobRequest) -> [String] {
        ArgumentBuilder.selectionArguments(for: request, context: buildContext)
    }

    func probe(_ url: URL, kind: LinkKind, selection: [String],
               progress: @escaping @MainActor @Sendable (ProbeProgress) -> Void) async throws -> ProbeResult {
        try await probeService.probe(url, kind: kind, selection: selection) { update in
            Task { @MainActor in progress(update) }
        }
    }

    func report(unreadable: [(url: URL, diagnosis: Diagnosis)]) {
        say(unreadable.count == 1 ? localized("One link couldn't be read") : localized("\(unreadable.count) links couldn't be read"),
            unreadable.map { "\($0.url.absoluteString)\n\($0.diagnosis.message)" }.joined(separator: "\n\n"))
    }

    /// Dropped or pasted: links, text and link files go into the field.
    func take(urls: [URL], texts: [String] = []) {
        Task {
            let files = urls.filter(\.isFileURL)
            let fromFiles = await Task.detached { files.flatMap { LinkExtractor.links(fromFileAt: $0) } }.value
            let links = (fromFiles + urls.filter { !$0.isFileURL }).map(\.absoluteString)
            let text = (links + texts).joined(separator: " ").split(whereSeparator: \.isNewline).joined(separator: " ")
            guard !text.isEmpty else {
                NSSound.beep()
                return
            }
            selection = .downloads
            field.text = text
        }
    }

    /// The checks before downloads enter the queue (SPEC §5), each question once for all of them.
    func add(_ planned: [PlannedDownload]) async -> Bool {
        let review = Intake.review(planned, jobs: jobs)
        var ready: [PlannedDownload] = []
        var again: [Intake.Again] = []
        for item in review.again {
            again.append(Intake.Again(planned: await whatItReplaces(item.planned).plan, date: item.date))
        }
        for plan in review.ready {
            let (checked, existing) = await whatItReplaces(plan)
            if let existing {
                again.append(Intake.Again(planned: checked, date: Self.modificationDate(of: existing) ?? .now))
            } else {
                ready.append(checked)
            }
        }
        if !again.isEmpty {
            switch await askAboutRepeats(again, others: ready.count) {
            case .again: ready += again.map(\.planned)
            case .skip: break
            case .cancel: return false
            }
        }
        if let shortage = Intake.shortage(for: ready, available: { DiskSpace.available(at: $0) },
                                          archived: { $0.usesArchive ? ArchiveFile.ids(in: $0.archiveFile) : [] }) {
            let answer = await ask(localized("Not enough free space"),
                                   localized("This needs about \(Format.bytes(shortage.needed)); \(Format.bytes(shortage.available)) are free."),
                                   [.init(title: localized("Download Anyway"), isDestructive: true)])
            if answer == nil { return false }
        }
        guard !Task.isCancelled else { return false } // the field was cleared meanwhile
        if let id = review.inQueue.first, ready.isEmpty { highlightedJob = id }
        for plan in ready { await enqueue(plan) }
        selection = .downloads
        return true
    }

    private func enqueue(_ plan: PlannedDownload) async {
        highlightedJob = await engine.enqueue(plan.request, title: plan.title, expectedEntryIDs: plan.entryIDs, thumbnailURL: plan.probe?.thumbnailURL, once: true)
    }

    private enum RepeatAnswer { case again, skip, cancel }

    private func askAboutRepeats(_ again: [Intake.Again], others: Int) async -> RepeatAnswer {
        if again.count == 1, others == 0 {
            let item = again[0]
            var message = localized("Download it again?")
            if let old = item.planned.request.replaces {
                message += " " + localized("The new file replaces “\(URL(filePath: old).lastPathComponent)” once it is complete; the old one goes to the Trash.")
            } else if item.planned.request.kind.isCollection {
                message += " " + localized("Only what isn't in its folder's archive yet is downloaded.")
            }
            let answer = await ask(localized("Downloaded on \(item.date.formatted(date: .long, time: .omitted))"), message, [.init(title: localized("Download Again"))])
            return answer == 0 ? .again : .cancel
        }
        let names = again.prefix(5).map { "• \($0.planned.title)" }.joined(separator: "\n") + (again.count > 5 ? "\n…" : "")
        let answer = await ask(again.count == 1 ? localized("One of these was downloaded before") : localized("\(again.count) of these were downloaded before"), names,
                               [.init(title: localized("Download Again")), .init(title: others > 0 ? localized("Skip Them") : localized("Skip All"))])
        return switch answer {
        case 0: .again
        case 1: .skip
        default: .cancel
        }
    }

    /// A single download whose very file is already there would replace it: asked first.
    private func whatItReplaces(_ plan: PlannedDownload) async -> (plan: PlannedDownload, existing: String?) {
        guard !plan.request.kind.isCollection, plan.request.fileName == nil, case let .item(item)? = plan.probe,
              let predicted = await probeService.predictedFile(for: plan.request, context: buildContext),
              let file = NameCheck.sameDownload(plan.request, predicted: predicted, itemID: item.id, page: item.webpageURL?.absoluteString, jobs: jobs)
        else { return (plan, nil) }
        var plan = plan
        plan.request.replace(file, with: item.id)
        return (plan, file)
    }

    private static func modificationDate(of path: String) -> Date? {
        (try? FileManager.default.attributesOfItem(atPath: path))?[.modificationDate] as? Date
    }

    // MARK: - Library

    /// Looks which Library files are gone (off the main thread: they may be on a slow disk).
    func checkLibraryFiles() async {
        let paths = library.map(\.file.path)
        let missing = await Task.detached { Set(paths.filter { !FileManager.default.fileExists(atPath: $0) }) }.value
        if missing != missingFiles { missingFiles = missing }
    }

    func reveal(files: [URL]) {
        let present = files.filter { FileManager.default.fileExists(atPath: $0.path) }
        guard !present.isEmpty else { return say(localized("File not found"), localized("It was moved, renamed or deleted since the download.")) }
        NSWorkspace.shared.activateFileViewerSelecting(present)
    }

    /// Downloads a finished file's own page again with another preset (SPEC §14 Library).
    func downloadAgain(_ row: LibraryEntry, as format: OutputFormat) {
        guard let job = jobs.first(where: { $0.id == row.jobID }), let item = job.finished.first(where: { $0.filepath == row.file.path }) else { return }
        downloadAgain(item, in: job, title: row.artist.isEmpty ? row.title : "\(row.artist) - \(row.title)", as: format)
    }

    private func downloadAgain(_ item: FinishedItem, in job: DownloadJob, title: String, as format: OutputFormat) {
        Task {
            var item = item
            if item.tags == nil { item.tags = try? await MediaInfo.inspect(URL(filePath: item.filepath), ffprobe: tools.toolPaths.ffprobe)?.tags }
            guard let request = Redownload.request(for: item, in: job, as: format, options: settings.options(for: format.mode)) else {
                say(localized("Can't download this again"), localized("The link this file came from isn't known any more."))
                return
            }
            if let id = Redownload.queued(request, in: jobs) {
                selection = .downloads
                highlightedJob = id
                return
            }
            if let old = request.replaces {
                let answer = await ask(localized("Replace “\(URL(filePath: old).lastPathComponent)”?"),
                                       localized("The current file stays until the new one is complete, then it goes to the Trash. The new one doesn't have changes you made to its tags."),
                                       [.init(title: localized("Download and Replace"))])
                guard answer != nil else { return }
            }
            await enqueue(PlannedDownload(request: request, title: title))
            selection = .downloads
        }
    }

    /// An MP4 QuickTime can't play: the original stream instead (SPEC §7).
    func downloadOriginal(of job: DownloadJob) {
        for item in job.finished where item.playable == false { downloadAgain(item, in: job, title: item.title, as: .originalVideo) }
    }

    /// Each file's own page (a channel job's link would be the whole channel).
    func copyLinks(_ rows: [LibraryEntry]) {
        let links = rows.compactMap { row -> String? in
            guard let job = jobs.first(where: { $0.id == row.jobID }) else { return nil }
            let item = job.finished.first { $0.filepath == row.file.path }
            return (item?.redownloadURL(in: job) ?? job.request.url).absoluteString
        }
        if !links.isEmpty { copy(links.joined(separator: "\n")) }
    }

    /// Removes rows from the Library; the files stay where they are.
    func forget(_ rows: [LibraryEntry]) {
        let engine = engine
        let files = Set(rows.map(\.file.path))
        let owners = jobs.filter { job in job.finished.contains { files.contains($0.filepath) } }.map(\.id)
        Task { for id in owners { await engine.forget(files: files, in: id) } }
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
                // Already gone: only the row is left to remove.
                if FileManager.default.fileExists(atPath: row.file.path) { problems.append(row.file.lastPathComponent) } else { moved.append(row) }
            }
        }
        forget(moved)
        if !problems.isEmpty { say(localized("Some files couldn't be moved to the Trash"), problems.joined(separator: "\n")) }
    }

    // MARK: - Queue

    func pause(_ job: DownloadJob) { let engine = engine; Task { await engine.pause(job.id) } }
    func resume(_ job: DownloadJob) { let engine = engine; Task { await engine.resume(job.id) } }
    func cancel(_ job: DownloadJob) { let engine = engine; Task { await engine.cancel(job.id) } }
    func retry(_ job: DownloadJob) { let engine = engine; Task { await engine.retry(job.id) } }
    /// Off the list; finished files stay in the Library.
    func remove(_ jobs: [DownloadJob]) { let engine = engine; Task { for job in jobs { await engine.remove(job.id) } } }

    /// Pauses what runs, or resumes what is paused.
    func togglePause(_ jobs: [DownloadJob]) {
        let running = jobs.filter(\.canPause)
        if running.isEmpty { jobs.filter { $0.state == .paused }.forEach(resume) } else { running.forEach(pause) }
    }

    /// ⌫ in the queue: downloads that still run are asked about first.
    func askToRemove(_ jobs: [DownloadJob]) {
        let active = jobs.filter { !$0.state.isFinished }
        guard !active.isEmpty else { return remove(jobs) }
        Task {
            let answer = await ask(active.count == 1 ? localized("Cancel “\(active[0].title)”?") : localized("Cancel \(active.count) downloads?"),
                                   localized("They are taken off the list. Files that are already complete stay in the Library."),
                                   [.init(title: localized("Cancel and Remove"), isDestructive: true)], dismissTitle: localized("Keep"))
            if answer == 0 { remove(jobs) }
        }
    }

    /// Double-click: the file itself, or where a list's files are.
    func open(_ job: DownloadJob) {
        guard job.finished.count == 1, FileManager.default.fileExists(atPath: job.finished[0].filepath) else { return reveal(job) }
        NSWorkspace.shared.open(URL(filePath: job.finished[0].filepath))
    }

    func showLog(_ job: DownloadJob) { logJob = job }

    func log(for job: DownloadJob) async -> String {
        await engine.log(for: job.id)?.text ?? localized("(No output yet.)")
    }

    /// The exact command, with the current tools and network settings.
    func copyCommand(for job: DownloadJob) {
        let engine = engine
        Task {
            guard let arguments = await engine.arguments(for: job.id) else { return }
            copy(ArgumentBuilder.commandLine(arguments: arguments, tools: tools.toolPaths))
        }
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
        // One Finder window: the files, or the folder they are spread over.
        if Set(files.map { $0.deletingLastPathComponent() }).count == 1 {
            NSWorkspace.shared.activateFileViewerSelecting(files)
        } else {
            NSWorkspace.shared.activateFileViewerSelecting([URL(filePath: job.request.destinationFolder)])
        }
    }

    // MARK: - Error buttons (SPEC §13)

    /// Does what the button next to an error says, for a job or (nil) the link in the field.
    /// Returns true when the Settings window should open.
    func perform(_ action: ErrorAction, diagnosis: Diagnosis, job: DownloadJob?) -> Bool {
        let engine = engine
        switch action {
        case .retryLaterGentleOrCookies, .pauseAndSwitchToGentle:
            if let job {
                let minutes = action == .pauseAndSwitchToGentle ? 30 : 0
                Task { await engine.retryGently(job.id, after: minutes) }
            } else {
                field.options.pace = .gentle
                field.tryAgain()
            }
        case .reinstallDeno:
            repair(job) { await self.reinstallDeno() }
        case .updateYtDlp:
            repair(job) { await self.updateTools() }
        case .retryRelaxedFormat:
            if let job { Task { await engine.retry(job.id, relaxedFormat: true) { _ in } } } else { field.tryAgain() }
        case .useReleasesTab:
            if let job, let url = URLNormalizer.channelURL(job.request.url, tab: ChannelTab.releases.rawValue) {
                field.text = url.absoluteString
            } else {
                field.choose(tab: .releases)
            }
        case .useMemberCookies, .useBrowserCookies:
            settingsPane = .network
            return true
        case .reinstallTools:
            settingsPane = .tools
            return true
        case .openStorageSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.settings.Storage") { NSWorkspace.shared.open(url) }
        case .chooseAnotherFolder:
            guard let folder = chooseFolder() else { return false }
            if let job {
                Task { await engine.retry(job.id, in: folder) }
            } else {
                field.customBaseFolder = folder
            }
        case .retryLater, .retry:
            if let job { retry(job) } else { field.tryAgain() }
        case .copyLog:
            if let job { Task { copy(await log(for: job)) } } else { copy(diagnosis.line) }
        case .skip, .none:
            break
        }
        return false
    }

    /// Repairs a tool, then tries the job or link again.
    private func repair(_ job: DownloadJob?, _ work: @escaping () async -> Bool) {
        Task {
            guard await work() else { return }
            configurationChanged()
            await probeService.clearCache()
            if let job { retry(job) } else { field.tryAgain() }
        }
    }

    private func reinstallDeno() async -> Bool {
        if tools.location == .homebrew { return await leaveHomebrew(localized("It can't repair those. Run “brew reinstall deno” in Terminal, or let Cratedigger use its own tools.")) }
        if await tools.reinstall([.deno]) { return true }
        say(localized("Deno couldn't be reinstalled"), tools.installError ?? localized("Try again in Settings ▸ Tools."))
        return false
    }

    private func leaveHomebrew(_ advice: String) async -> Bool {
        guard await ask(localized("Cratedigger uses your Homebrew tools"), advice, [.init(title: localized("Use Cratedigger's Own Tools"))]) == 0 else { return false }
        await tools.useOwnTools()
        return tools.allRunning
    }

    private func updateTools() async -> Bool {
        switch await tools.updateNow() {
        case .updated: return true
        case .homebrew:
            return await leaveHomebrew(localized("It can't update those. Run “brew upgrade yt-dlp” in Terminal, or let Cratedigger use its own tools, which it keeps up to date."))
        case .nothingNewer:
            say(localized("yt-dlp is up to date"), localized("Its newest version can't handle this link yet. Try again in a day or two, or switch to the Nightly channel in Settings ▸ Tools."))
        case let .failed(message):
            say(localized("The update didn't work"), message)
        }
        return false
    }

    func chooseFolder() -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = localized("Choose")
        panel.message = localized("Downloads go into this folder (playlists and channels get a sub-folder).")
        panel.preventsApplicationTerminationWhenModal = false
        return panel.runModal() == .OK ? panel.url : nil
    }

    // MARK: - Engine events and saving

    private func apply(_ event: EngineEvent) {
        switch event {
        case let .updated(job):
            let index = jobs.firstIndex { $0.id == job.id }
            let old = index.map { jobs[$0] }
            if let notice = DownloadNotice.between(old, job) { notify(notice) }
            if let index { jobs[index] = job } else { jobs.append(job) }
            if (old?.finished ?? []) != job.finished { library = LibraryEntry.all(in: jobs) }
            // Progress alone is nothing to keep.
            if old?.forDisk != job.forDisk { scheduleSave() }
        case let .removed(id):
            jobs.removeAll { $0.id == id }
            library = LibraryEntry.all(in: jobs)
            scheduleSave()
        }
        updateSummary()
    }

    private func updateSummary() {
        let next = QueueSummary(jobs)
        guard next != summary else { return }
        summary = next
        summaryChanged(next)
    }

    /// Saves at most every 2 s while jobs change, and once more on quit.
    private func scheduleSave() {
        guard !saveScheduled else { return }
        saveScheduled = true
        Task {
            try? await Task.sleep(for: .seconds(2))
            saveScheduled = false
            guard listLoaded, mayWriteList, !isQuitting else { return }
            try? await store.save(jobs, keeping: unreadableJobs)
        }
    }

    func saveNow() {
        guard listLoaded, mayWriteList, !isQuitting else { return }
        try? JobStore.write(jobs, keeping: unreadableJobs, to: store.file)
    }
}
