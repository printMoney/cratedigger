import Foundation
import Observation

/// What a running probe already knows about a list.
public struct ProbeProgress: Sendable, Equatable {
    public var head: ProbeCollection?
    public var found: Int

    public init(head: ProbeCollection? = nil, found: Int = 0) {
        self.head = head
        self.found = found
    }
}

/// What the smart field needs from the app (a stand-in in tests).
@MainActor
public protocol SmartFieldHost: AnyObject {
    var readyToDownload: Bool { get }
    var paths: AppPaths { get }
    /// Settings for new downloads in this mode.
    func defaultOptions(for mode: MediaMode) -> DownloadOptions
    func selectionArguments(for request: JobRequest) -> [String]
    func probe(_ url: URL, kind: LinkKind, selection: [String],
               progress: @escaping @MainActor @Sendable (ProbeProgress) -> Void) async throws -> ProbeResult
    /// Asks what needs asking and queues. false: the user cancelled, nothing was added.
    func add(_ planned: [PlannedDownload]) async -> Bool
    /// Links of a batch that couldn't be read.
    func report(unreadable: [(url: URL, diagnosis: Diagnosis)])
}

/// The hero field's brain: what was pasted, what it is, how it will be downloaded
/// (SPEC §6, §14). Every probe has a number; only the newest one may change anything.
@MainActor
@Observable
public final class SmartField {
    public enum Detection: Equatable, Sendable {
        case idle
        /// Plain words (search itself is a later item).
        case search(String)
        /// Several links at once: one job each, with one shared preset.
        case links([URL])
        case probing(Classification)
        case ready(Classification, ProbeResult)
        case failed(Classification, Diagnosis)
    }

    @ObservationIgnored public weak var host: (any SmartFieldHost)?
    public var text = "" {
        didSet { if text != oldValue { scheduleDetection() } }
    }
    public private(set) var detection: Detection = .idle
    public private(set) var mode: MediaMode = .music
    public var musicFormat: OutputFormat {
        didSet { if musicFormat != oldValue { formatChanged(musicFormat) } }
    }
    public var videoFormat: OutputFormat {
        didSet { if videoFormat != oldValue { formatChanged(videoFormat) } }
    }
    public var options = DownloadOptions()
    /// Folder chosen with the folder pill for this link (else the standard folder).
    public var customBaseFolder: URL?
    /// "Adding…": the downloads are being checked and queued.
    public private(set) var isAdding = false
    /// "Scanning… 340 found" while a list is being read.
    public private(set) var progress: ProbeProgress?
    /// A video opened from a playlist: how many the whole playlist has (nil until known).
    public private(set) var playlistCount: Int?
    /// Return was pressed while the link was still being looked at.
    public private(set) var startsWhenReady = false

    /// The text `detection` is about: what was pasted a moment ago may not be looked at yet.
    @ObservationIgnored private var detectedText = ""
    /// What the text says; `detection` may show a tab or the whole playlist instead.
    @ObservationIgnored private var source: Classification?
    @ObservationIgnored private var userPickedMode = false
    @ObservationIgnored private var optionsByMode: [MediaMode: DownloadOptions] = [:]
    /// Number of the newest probe: results and errors of older ones are dropped.
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var detectTask: Task<Void, Never>?
    @ObservationIgnored private var probeTask: Task<Void, Never>?
    @ObservationIgnored private var countTask: Task<Void, Never>?
    @ObservationIgnored private var addTask: Task<Void, Never>?
    /// Number of the newest download that is being added.
    @ObservationIgnored private var addNumber = 0
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let debounce: Duration

    private static let standardMusicFormat = OutputFormat.m4a
    private static let standardVideoFormat = OutputFormat.mp4

    public init(defaults: UserDefaults, debounce: Duration = .milliseconds(300)) {
        self.defaults = defaults
        self.debounce = debounce
        musicFormat = OutputFormat(rawValue: defaults.string(forKey: "musicPreset") ?? "").flatMap { $0.mode == .music ? $0 : nil } ?? Self.standardMusicFormat
        videoFormat = OutputFormat(rawValue: defaults.string(forKey: "videoPreset") ?? "").flatMap { $0.mode == .video ? $0 : nil } ?? Self.standardVideoFormat
    }

    public var format: OutputFormat {
        get { mode == .music ? musicFormat : videoFormat }
        set { if newValue.mode == .music { musicFormat = newValue } else { videoFormat = newValue } }
    }

    public var hasDetection: Bool {
        switch detection {
        case .idle, .search: false
        default: true
        }
    }

    public var canDownload: Bool {
        guard host?.readyToDownload == true, !isAdding else { return false }
        switch detection {
        case .ready: return options.filters.selectedIDs != [] // nothing picked
        case .links: return true
        default: return false
        }
    }

    // MARK: - Detection

    private func scheduleDetection() {
        detectTask?.cancel()
        let snapshot = text
        detectTask = Task {
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            detect(snapshot)
        }
    }

    private func detect(_ text: String) {
        detectedText = text
        switch LinkExtractor.parse(text) {
        case .empty:
            forget()
            detection = .idle
        case let .search(query):
            forget()
            detection = .search(query)
        case let .links(urls):
            var unique: [URL] = []
            for url in urls where !unique.contains(url) { unique.append(url) }
            if unique.count == 1 {
                begin(URLClassifier.classify(url: unique[0]))
            } else {
                beginBatch(unique)
            }
        }
    }

    /// A single link. Typing a space after it changes nothing.
    private func begin(_ classification: Classification) {
        if classification == source {
            switch detection {
            case .probing, .ready: return
            default: break
            }
        }
        forget()
        source = classification
        mode = ModeRules.mode(for: classification, lastModeForHost: lastMode(for: classification.url))
        options = host?.defaultOptions(for: mode) ?? DownloadOptions()
        startProbe(classification)
    }

    private func beginBatch(_ urls: [URL]) {
        if case .links(urls) = detection { return }
        forget()
        let modes = urls.map { ModeRules.mode(for: URLClassifier.classify(url: $0), lastModeForHost: lastMode(for: $0)) }
        mode = modes.filter { $0 == .music }.count * 2 >= modes.count ? .music : .video
        options = host?.defaultOptions(for: mode) ?? DownloadOptions()
        detection = .links(urls)
    }

    /// Everything that belonged to the previous link.
    private func forget() {
        generation += 1
        probeTask?.cancel()
        countTask?.cancel()
        source = nil
        userPickedMode = false
        optionsByMode = [:]
        customBaseFolder = nil
        progress = nil
        playlistCount = nil
        startsWhenReady = false
        options = host?.defaultOptions(for: mode) ?? DownloadOptions()
    }

    private func startProbe(_ classification: Classification) {
        guard let host else { return }
        generation += 1
        let number = generation
        probeTask?.cancel()
        progress = nil
        detection = .probing(classification)
        let planned = JobPlanner.request(for: classification, probe: nil, format: format, options: options, paths: host.paths)
        let selection = host.selectionArguments(for: planned)
        probeTask = Task { [weak self] in
            do {
                let result = try await host.probe(classification.url, kind: classification.kind, selection: selection) { progress in
                    if self?.generation == number { self?.progress = progress }
                }
                guard let self, number == generation else { return }
                found(result, for: classification)
            } catch {
                guard let self, number == generation, !(error is CancellationError) else { return }
                progress = nil
                startsWhenReady = false
                detection = .failed(classification, Self.diagnosis(of: error))
            }
        }
    }

    private func found(_ result: ProbeResult, for classification: Classification) {
        progress = nil
        // Without a rule from the link, the probe decides: "Music" category, "… - Topic" channel.
        if !userPickedMode, ModeRules.mode(for: classification) == nil {
            let last = lastMode(for: classification.url)
            let decided: MediaMode = switch result {
            case let .item(item): ModeRules.mode(for: classification, categories: item.categories, channel: item.channel, lastModeForHost: last)
            case let .collection(collection): ModeRules.mode(for: classification, channel: collection.channel, lastModeForHost: last)
            }
            if decided != mode {
                switchMode(to: decided)
                if case .item = result { return startProbe(classification) } // the badge needs the other preset's format
            }
        }
        detection = .ready(classification, result)
        if case .item = result, let playlist = classification.playlistURL { countItems(of: playlist) }
        if startsWhenReady {
            startsWhenReady = false
            download()
        }
    }

    static func diagnosis(of error: any Error) -> Diagnosis {
        if case let ProbeError.failed(diagnosis?) = error { return diagnosis }
        return Diagnosis(kind: .other, line: "ERROR: yt-dlp couldn't read this link.")
    }

    // MARK: - Choices

    /// The user switched Music/Video: remembered for this site.
    public func setMode(_ newMode: MediaMode) {
        guard newMode != mode else { return }
        pickMode(newMode)
        if let source { remember(newMode, for: source.url) }
    }

    /// Screenshots and checks: pick the mode without remembering it.
    public func overrideMode(_ newMode: MediaMode) {
        guard newMode != mode else {
            userPickedMode = true
            return
        }
        pickMode(newMode)
    }

    private func pickMode(_ newMode: MediaMode) {
        switchMode(to: newMode)
        userPickedMode = true
        probeAgainIfNeeded()
    }

    /// Music and Video have their own defaults; what was changed for this link comes along.
    private func switchMode(to newMode: MediaMode) {
        let oldDefaults = host?.defaultOptions(for: mode) ?? DownloadOptions()
        let newDefaults = optionsByMode[newMode] ?? host?.defaultOptions(for: newMode) ?? DownloadOptions()
        optionsByMode[mode] = options
        options = Self.carry(options, over: oldDefaults, into: newDefaults)
        mode = newMode
    }

    static func carry(_ edited: DownloadOptions, over old: DownloadOptions, into new: DownloadOptions) -> DownloadOptions {
        var result = new
        result.filters = edited.filters
        if edited.numbering != old.numbering { result.numbering = edited.numbering }
        if edited.pace != old.pace { result.pace = edited.pace }
        if edited.extraArguments != old.extraArguments { result.extraArguments = edited.extraArguments }
        if edited.appendID != old.appendID { result.appendID = edited.appendID }
        if edited.datePrefix != old.datePrefix { result.datePrefix = edited.datePrefix }
        if edited.customTemplate != old.customTemplate { result.customTemplate = edited.customTemplate }
        return result
    }

    private func formatChanged(_ format: OutputFormat) {
        defaults.set(format.rawValue, forKey: format.mode == .music ? "musicPreset" : "videoPreset")
        if format.mode == mode { probeAgainIfNeeded() }
    }

    /// A single item's badge and size belong to one preset. Lists are the same for all.
    private func probeAgainIfNeeded() {
        switch detection {
        case let .ready(classification, .item): startProbe(classification)
        case let .probing(classification) where !classification.kind.isCollection: startProbe(classification)
        default: break
        }
    }

    /// Other tabs of the channel on screen (nil: it isn't a channel).
    public var channelTabs: (tabs: [ChannelTab], selected: ChannelTab)? {
        guard let source, source.site == .youtube, source.kind == .channel || source.kind == .artistReleases,
              let current = currentClassification, let selected = current.channelTab,
              URLNormalizer.channelURL(source.url, tab: "x") != nil else { return nil }
        return ([.videos, .releases, .shorts, .streams, .playlists], selected)
    }

    public func choose(tab: ChannelTab) {
        guard let current = currentClassification, current.channelTab != tab,
              let url = URLNormalizer.channelURL(current.url, tab: tab.rawValue) else { return }
        show(URLClassifier.classify(url: url))
    }

    /// "This video / Whole playlist" for a video that was opened from a playlist.
    public var isWholePlaylist: Bool? {
        guard source?.playlistURL != nil else { return nil }
        return currentClassification != source
    }

    public func choose(wholePlaylist: Bool) {
        guard let source, let playlist = source.playlistURL, wholePlaylist != isWholePlaylist else { return }
        show(wholePlaylist ? URLClassifier.classify(url: playlist) : source)
    }

    /// Another view of the same link: picks of the old list mean nothing there.
    private func show(_ classification: Classification) {
        options.filters.selectedIDs = nil
        startsWhenReady = false
        countTask?.cancel()
        if !userPickedMode, let ruled = ModeRules.mode(for: classification), ruled != mode { switchMode(to: ruled) }
        startProbe(classification)
    }

    private var currentClassification: Classification? {
        switch detection {
        case let .probing(classification), let .ready(classification, _), let .failed(classification, _): classification
        default: nil
        }
    }

    /// Tries a link that couldn't be read once more (after an update, new cookies …).
    public func tryAgain() {
        if case let .failed(classification, _) = detection { startProbe(classification) }
    }

    private func countItems(of playlist: URL) {
        guard let host, playlistCount == nil else { return }
        let number = generation
        countTask = Task {
            let classification = URLClassifier.classify(url: playlist)
            guard case let .collection(list)? = try? await host.probe(playlist, kind: classification.kind, selection: [], progress: { _ in }) else { return }
            if number == generation { playlistCount = list.entryCount }
        }
    }

    // MARK: - Memory

    private func lastMode(for url: URL) -> MediaMode? {
        let modes = defaults.dictionary(forKey: "lastModeForHost") as? [String: String] ?? [:]
        return modes[ModeRules.hostKey(for: url)].flatMap(MediaMode.init(rawValue:))
    }

    private func remember(_ mode: MediaMode, for url: URL) {
        var modes = defaults.dictionary(forKey: "lastModeForHost") as? [String: String] ?? [:]
        modes[ModeRules.hostKey(for: url)] = mode.rawValue
        defaults.set(modes, forKey: "lastModeForHost")
    }

    /// Settings ▸ Advanced ▸ Reset: standard presets, and this link's options from the reset settings.
    public func resetPresets() {
        musicFormat = Self.standardMusicFormat
        videoFormat = Self.standardVideoFormat
        optionsByMode = [:]
        let filters = options.filters
        options = host?.defaultOptions(for: mode) ?? DownloadOptions()
        options.filters = filters
    }

    // MARK: - Download

    /// The job the Download button would create (also feeds the folder pill and Copy Command).
    public var plannedRequest: JobRequest? {
        guard case let .ready(classification, result) = detection else { return nil }
        return request(for: classification, result)
    }

    private func request(for classification: Classification, _ result: ProbeResult) -> JobRequest? {
        guard var paths = host?.paths else { return nil }
        if let customBaseFolder {
            paths.musicFolder = customBaseFolder
            paths.moviesFolder = customBaseFolder
        }
        return JobPlanner.request(for: classification, probe: result, format: format, options: options, paths: paths)
    }

    /// Folder for the folder pill: the planned one, or where a batch goes.
    public var destinationFolder: String? {
        if let plannedRequest { return plannedRequest.destinationFolder }
        guard case .links = detection, let host else { return nil }
        return (customBaseFolder ?? (mode == .music ? host.paths.musicFolder : host.paths.moviesFolder)).path
    }

    /// Looking at the options again: no start on its own any more.
    public func waitForDownload() { startsWhenReady = false }

    /// Return or the Download button. What the text says now counts: a link that isn't known
    /// yet is downloaded as soon as it is.
    public func download() {
        guard let host, host.readyToDownload, !isAdding else { return }
        if text != detectedText {
            detectTask?.cancel()
            detect(text)
        }
        switch detection {
        case .probing:
            startsWhenReady = true
        case let .ready(classification, result):
            guard canDownload, let request = plannedRequest else { return }
            remember(mode, for: classification.url)
            let snapshot = text
            let number = startAdding()
            addTask = Task {
                let added = await host.add([PlannedDownload(request: request, probe: result)])
                guard number == addNumber else { return }
                isAdding = false
                // Cancelled: the link and every choice stay. Edited meanwhile: the new text stays.
                if added, text == snapshot { reset() }
            }
        case let .links(urls):
            addBatch(urls, host: host)
        default:
            break
        }
    }

    private func startAdding() -> Int {
        isAdding = true
        addNumber += 1
        return addNumber
    }

    /// Several links: each is read and queued on its own, in order, with the shared preset.
    private func addBatch(_ urls: [URL], host: any SmartFieldHost) {
        let number = startAdding()
        let snapshot = text
        let (format, options, mode) = (format, options, mode)
        var paths = host.paths
        if let customBaseFolder {
            paths.musicFolder = customBaseFolder
            paths.moviesFolder = customBaseFolder
        }
        addTask = Task {
            var planned: [PlannedDownload] = []
            var unreadable: [(url: URL, diagnosis: Diagnosis)] = []
            for url in urls {
                let classification = URLClassifier.classify(url: url)
                let first = JobPlanner.request(for: classification, probe: nil, format: format, options: options, paths: paths)
                do {
                    let result = try await host.probe(url, kind: classification.kind, selection: host.selectionArguments(for: first), progress: { _ in })
                    planned.append(PlannedDownload(
                        request: JobPlanner.request(for: classification, probe: result, format: format, options: options, paths: paths), probe: result))
                    remember(mode, for: url)
                } catch {
                    unreadable.append((url, Self.diagnosis(of: error)))
                }
                guard number == addNumber else { return } // the field was cleared
            }
            let added = planned.isEmpty ? true : await host.add(planned)
            guard number == addNumber else { return }
            isAdding = false
            if text == snapshot {
                // What wasn't queued stays in the field: everything after Cancel, else the unreadable links.
                let left = added ? unreadable.map(\.url) : urls
                if left.isEmpty { reset() } else if left.count < urls.count { text = left.map(\.absoluteString).joined(separator: " ") }
            }
            if !unreadable.isEmpty { host.report(unreadable: unreadable) }
        }
    }

    // MARK: - Menu bar and hotkey

    /// Reads links that were not typed into the field (clipboard) and plans their downloads.
    /// Without a preset the same rules decide as in the window: site, probe, last mode.
    public func planQuickly(_ text: String, format chosen: OutputFormat?) async -> (planned: [PlannedDownload], unreadable: [(url: URL, diagnosis: Diagnosis)]) {
        var planned: [PlannedDownload] = []
        var unreadable: [(url: URL, diagnosis: Diagnosis)] = []
        guard let host, case let .links(urls) = LinkExtractor.parse(text) else { return ([], []) }
        var seen: Set<URL> = []
        for url in urls where seen.insert(url).inserted {
            let classification = URLClassifier.classify(url: url)
            var mode = chosen?.mode ?? ModeRules.mode(for: classification, lastModeForHost: lastMode(for: url))
            func probe() async throws -> ProbeResult {
                let format = chosen ?? (mode == .music ? musicFormat : videoFormat)
                let first = JobPlanner.request(for: classification, probe: nil, format: format, options: host.defaultOptions(for: mode), paths: host.paths)
                return try await host.probe(url, kind: classification.kind, selection: host.selectionArguments(for: first), progress: { _ in })
            }
            do {
                var result = try await probe()
                if chosen == nil, ModeRules.mode(for: classification) == nil {
                    let decided: MediaMode = switch result {
                    case let .item(item): ModeRules.mode(for: classification, categories: item.categories, channel: item.channel, lastModeForHost: lastMode(for: url))
                    case let .collection(list): ModeRules.mode(for: classification, channel: list.channel, lastModeForHost: lastMode(for: url))
                    }
                    if decided != mode {
                        mode = decided
                        if case .item = result { result = try await probe() }
                    }
                }
                let format = chosen ?? (mode == .music ? musicFormat : videoFormat)
                planned.append(PlannedDownload(
                    request: JobPlanner.request(for: classification, probe: result, format: format, options: host.defaultOptions(for: mode), paths: host.paths),
                    probe: result))
            } catch {
                unreadable.append((url, Self.diagnosis(of: error)))
            }
        }
        return (planned, unreadable)
    }

    /// ✕: nothing of this is added any more, unless it already was.
    public func reset() {
        addTask?.cancel()
        addNumber += 1
        isAdding = false
        text = ""
        detectTask?.cancel()
        detectedText = ""
        forget()
        detection = .idle
    }
}
