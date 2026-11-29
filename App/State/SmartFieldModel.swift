import CratediggerKit
import Foundation
import Observation

/// The hero field: what was pasted, what it is, how it will be downloaded (SPEC §6, §14).
@Observable
final class SmartFieldModel {
    enum Detection: Equatable {
        case idle
        /// Plain words: "Search YouTube for …" (search itself is a later item).
        case search(String)
        /// Several links at once: each becomes its own job.
        case links([URL])
        case probing(Classification)
        case ready(Classification, ProbeResult)
        case failed(Classification?, title: String, message: String)
    }

    weak var app: AppModel?
    var text = "" {
        didSet { if text != oldValue { scheduleDetection() } }
    }
    private(set) var detection: Detection = .idle
    private(set) var mode: MediaMode = .music
    var musicFormat: OutputFormat {
        didSet { UserDefaults.standard.set(musicFormat.rawValue, forKey: "musicPreset") }
    }
    var videoFormat: OutputFormat {
        didSet { UserDefaults.standard.set(videoFormat.rawValue, forKey: "videoPreset") }
    }
    var options = DownloadOptions()
    /// Folder chosen with the folder pill for this download (else the default base).
    var customBaseFolder: URL?
    private(set) var isEnqueueingLinks = false
    private var detectTask: Task<Void, Never>?
    private var userPickedMode = false

    private static let standardMusicFormat = OutputFormat.m4a
    private static let standardVideoFormat = OutputFormat.mp4

    init() {
        let defaults = UserDefaults.standard
        musicFormat = OutputFormat(rawValue: defaults.string(forKey: "musicPreset") ?? "") ?? Self.standardMusicFormat
        videoFormat = OutputFormat(rawValue: defaults.string(forKey: "videoPreset") ?? "") ?? Self.standardVideoFormat
    }

    /// Settings ▸ Advanced ▸ Reset: standard presets, and the field's options from the reset settings.
    func resetPresets() {
        musicFormat = Self.standardMusicFormat
        videoFormat = Self.standardVideoFormat
        options = app?.settings.options(for: mode) ?? DownloadOptions()
        reprobeIfNeeded()
    }

    var format: OutputFormat {
        get { mode == .music ? musicFormat : videoFormat }
        set {
            if newValue.mode == .music { musicFormat = newValue } else { videoFormat = newValue }
            reprobeIfNeeded()
        }
    }

    var hasDetection: Bool {
        switch detection {
        case .idle, .search: false
        default: true
        }
    }

    var canDownload: Bool {
        guard app?.readyToDownload == true, !isEnqueueingLinks else { return false }
        switch detection {
        case .ready, .links: return true
        default: return false
        }
    }

    // MARK: - Detection

    func scheduleDetection() {
        detectTask?.cancel()
        let snapshot = text
        detectTask = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await detect(snapshot)
        }
    }

    private func detect(_ text: String) async {
        switch LinkExtractor.parse(text) {
        case .empty:
            detection = .idle
        case let .search(query):
            detection = .search(query)
        case let .links(urls):
            guard urls.count == 1 else {
                detection = .links(urls)
                return
            }
            let classification = URLClassifier.classify(url: urls[0])
            userPickedMode = false
            mode = ModeRules.mode(for: classification, lastModeForHost: lastMode(for: classification.url))
            options = app?.settings.options(for: mode) ?? DownloadOptions()
            detection = .probing(classification)
            await probe(classification)
        }
    }

    private func probe(_ classification: Classification) async {
        guard let app else { return }
        let planned = JobPlanner.request(for: classification, probe: nil, format: format, options: options, paths: app.paths)
        let selection = ArgumentBuilder.selectionArguments(for: planned, context: app.buildContext)
        do {
            let result = try await app.probe.probe(classification.url, kind: classification.kind, selection: selection)
            guard !Task.isCancelled, isCurrent(classification) else { return }
            // Without a rule from the link, the probe decides: "Music" category, "… - Topic" channel.
            if !userPickedMode, ModeRules.mode(for: classification) == nil {
                let decided: MediaMode = switch result {
                case let .item(item):
                    ModeRules.mode(for: classification, categories: item.categories, channel: item.channel,
                                   lastModeForHost: lastMode(for: classification.url))
                case let .collection(collection):
                    ModeRules.mode(for: classification, channel: collection.channel, lastModeForHost: lastMode(for: classification.url))
                }
                if decided != mode, case .item = result {
                    mode = decided
                    options = app.settings.options(for: decided)
                    await probe(classification) // the badge needs the other preset's format
                    return
                }
                if decided != mode { options = app.settings.options(for: decided) }
                mode = decided
            }
            detection = .ready(classification, result)
        } catch {
            guard isCurrent(classification) else { return }
            if case let ProbeError.failed(diagnosis?) = error {
                detection = .failed(classification, title: diagnosis.title, message: diagnosis.message)
            } else {
                detection = .failed(classification, title: "Couldn't read this link", message: "\(error)")
            }
        }
    }

    private func isCurrent(_ classification: Classification) -> Bool {
        switch detection {
        case let .probing(current), let .ready(current, _), let .failed(current?, _, _): current == classification
        default: false
        }
    }

    /// The user switched Music/Video: remember it for this site; single items need a new probe.
    func setMode(_ newMode: MediaMode) {
        guard newMode != mode else { return }
        mode = newMode
        options = app?.settings.options(for: newMode) ?? DownloadOptions()
        userPickedMode = true
        if case let .ready(classification, _) = detection {
            var modes = UserDefaults.standard.dictionary(forKey: "lastModeForHost") as? [String: String] ?? [:]
            modes[ModeRules.hostKey(for: classification.url)] = newMode.rawValue
            UserDefaults.standard.set(modes, forKey: "lastModeForHost")
        }
        reprobeIfNeeded()
    }

    /// Screenshots and checks: pick the mode without remembering it for the site.
    func overrideMode(_ newMode: MediaMode) {
        userPickedMode = true
        guard newMode != mode else { return }
        mode = newMode
        options = app?.settings.options(for: newMode) ?? DownloadOptions()
        reprobeIfNeeded()
    }

    private func reprobeIfNeeded() {
        guard case let .ready(classification, result) = detection, case .item = result else { return }
        detection = .probing(classification)
        detectTask?.cancel()
        detectTask = Task { await probe(classification) }
    }

    private func lastMode(for url: URL) -> MediaMode? {
        let modes = UserDefaults.standard.dictionary(forKey: "lastModeForHost") as? [String: String] ?? [:]
        return modes[ModeRules.hostKey(for: url)].flatMap(MediaMode.init(rawValue:))
    }

    // MARK: - Download

    /// The job the Download button would create (also feeds the folder pill and Copy command).
    var plannedRequest: JobRequest? {
        guard let app, case let .ready(classification, result) = detection else { return nil }
        var paths = app.paths
        if let customBaseFolder {
            paths.musicFolder = customBaseFolder
            paths.moviesFolder = customBaseFolder
        }
        return JobPlanner.request(for: classification, probe: result, format: format, options: options, paths: paths)
    }

    func download() {
        guard let app, canDownload else { return }
        switch detection {
        case let .ready(_, result):
            guard let request = plannedRequest else { return }
            app.enqueue(request, probe: result)
            reset()
        case let .links(urls):
            enqueue(urls, app: app)
        default:
            break
        }
    }

    /// Several links: each is probed and queued on its own, in order.
    private func enqueue(_ urls: [URL], app: AppModel) {
        isEnqueueingLinks = true
        let format = format
        let options = options
        Task {
            var problems: [String] = []
            for url in urls {
                let classification = URLClassifier.classify(url: url)
                let planned = JobPlanner.request(for: classification, probe: nil, format: format, options: options, paths: app.paths)
                do {
                    let result = try await app.probe.probe(url, kind: classification.kind,
                                                           selection: ArgumentBuilder.selectionArguments(for: planned, context: app.buildContext))
                    app.enqueue(JobPlanner.request(for: classification, probe: result, format: format, options: options, paths: app.paths),
                                probe: result)
                } catch {
                    problems.append("\(url.absoluteString): \(error)")
                }
            }
            isEnqueueingLinks = false
            if problems.isEmpty {
                reset()
            } else {
                app.alert = .message("Some links couldn't be read", problems.joined(separator: "\n"))
            }
        }
    }

    func reset() {
        detectTask?.cancel()
        text = ""
        detection = .idle
        customBaseFolder = nil
        options = app?.settings.options(for: mode) ?? DownloadOptions()
    }
}
