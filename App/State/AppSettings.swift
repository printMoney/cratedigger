import CratediggerKit
import Foundation
import Observation

/// Preferences that shape new downloads and the engine (Settings ▸ Music, Video,
/// Network, Advanced). Stored in UserDefaults; options as tolerant JSON.
@Observable
final class AppSettings {
    private let defaults = UserDefaults.app
    /// Bumped on every change; the app reconfigures the engine and probe when it moves.
    private(set) var revision = 0

    /// nil = the standard folder (~/Music/Cratedigger, ~/Movies/Cratedigger).
    var musicFolder: URL? { didSet { store(musicFolder?.path, "musicFolder", changed: musicFolder != oldValue) } }
    var moviesFolder: URL? { didSet { store(moviesFolder?.path, "moviesFolder", changed: moviesFolder != oldValue) } }
    var musicOptions: DownloadOptions { didSet { store(Self.json(musicOptions), "musicOptions", changed: musicOptions != oldValue) } }
    var videoOptions: DownloadOptions { didSet { store(Self.json(videoOptions), "videoOptions", changed: videoOptions != oldValue) } }
    var parallelJobs: Int { didSet { store(parallelJobs, "parallelJobs", changed: parallelJobs != oldValue) } }
    /// yt-dlp `--limit-rate` value such as "2M"; empty = no limit.
    var rateLimit: String { didSet { store(rateLimit, "rateLimit", changed: rateLimit != oldValue) } }
    var proxy: String { didSet { store(proxy, "proxy", changed: proxy != oldValue) } }
    var cookies: NetworkOptions.Cookies { didSet { store(Self.json(cookies), "cookies", changed: cookies != oldValue) } }
    /// Pauses between items and requests for new downloads (the Options sheet can change one download).
    var pace: Pace { didSet { store(pace.rawValue, "pace", changed: pace != oldValue) } }
    /// Added to every download (Settings ▸ Advanced).
    var extraArguments: String { didSet { store(extraArguments, "extraArguments", changed: extraArguments != oldValue) } }
    /// Where unfinished downloads wait; nil = the app's cache folder.
    var tempFolder: URL? { didSet { store(tempFolder?.path, "tempFolder", changed: tempFolder != oldValue) } }
    /// Cancel keeps partial files, so Retry continues where it stopped.
    var keepPartialFiles: Bool { didSet { store(keepPartialFiles, "keepPartialFiles", changed: keepPartialFiles != oldValue) } }
    // Settings ▸ General.
    var showMenuBarIcon: Bool { didSet { store(showMenuBarIcon, "showMenuBarIcon", changed: showMenuBarIcon != oldValue) } }
    var keepRunning: Bool { didSet { store(keepRunning, "keepRunning", changed: keepRunning != oldValue) } }
    /// Downloads the clipboard's link from anywhere; nil = off.
    var hotKey: HotKey? { didSet { store(Self.json(hotKey), "hotKey", changed: hotKey != oldValue) } }
    var notifyFinished: Bool { didSet { store(notifyFinished, "notifyFinished", changed: notifyFinished != oldValue) } }
    var notifyFailed: Bool { didSet { store(notifyFailed, "notifyFailed", changed: notifyFailed != oldValue) } }
    /// Preset of the menu bar's "Download as …".
    var quickFormat: OutputFormat { didSet { store(quickFormat.rawValue, "quickFormat", changed: quickFormat != oldValue) } }

    init() {
        musicFolder = defaults.string(forKey: "musicFolder").map { URL(filePath: $0, directoryHint: .isDirectory) }
        moviesFolder = defaults.string(forKey: "moviesFolder").map { URL(filePath: $0, directoryHint: .isDirectory) }
        musicOptions = Self.load(DownloadOptions.self, "musicOptions") ?? DownloadOptions()
        var video = DownloadOptions()
        video.tidyTitles = false
        videoOptions = Self.load(DownloadOptions.self, "videoOptions") ?? video
        parallelJobs = min(max(defaults.object(forKey: "parallelJobs") as? Int ?? 3, 1), 6)
        rateLimit = defaults.string(forKey: "rateLimit") ?? ""
        proxy = defaults.string(forKey: "proxy") ?? ""
        cookies = Self.load(NetworkOptions.Cookies.self, "cookies") ?? .none
        pace = Pace(rawValue: defaults.string(forKey: "pace") ?? "") ?? .automatic
        extraArguments = defaults.string(forKey: "extraArguments") ?? ""
        tempFolder = defaults.string(forKey: "tempFolder").map { URL(filePath: $0, directoryHint: .isDirectory) }
        keepPartialFiles = defaults.bool(forKey: "keepPartialFiles")
        showMenuBarIcon = defaults.object(forKey: "showMenuBarIcon") as? Bool ?? true
        keepRunning = defaults.object(forKey: "keepRunning") as? Bool ?? true
        hotKey = Self.load(HotKey?.self, "hotKey") ?? HotKey.preferred(isTaken: HotKeyCenter.isUsedByMacOS)
        notifyFinished = defaults.object(forKey: "notifyFinished") as? Bool ?? true
        notifyFailed = defaults.object(forKey: "notifyFailed") as? Bool ?? true
        quickFormat = OutputFormat(rawValue: defaults.string(forKey: "quickFormat") ?? "") ?? .m4a
    }

    /// Defaults for a new download in this mode (plus the global pace and extra arguments).
    func options(for mode: MediaMode) -> DownloadOptions {
        var options = mode == .music ? musicOptions : videoOptions
        options.pace = pace
        let extra = extraArguments.trimmingCharacters(in: .whitespaces)
        if !extra.isEmpty { options.extraArguments = [extra, options.extraArguments].filter { !$0.isEmpty }.joined(separator: " ") }
        return options
    }

    var network: NetworkOptions {
        var network = NetworkOptions()
        network.rateLimit = rateLimit.isEmpty ? nil : rateLimit
        network.proxy = proxy.isEmpty ? nil : proxy
        network.cookies = cookies
        return network
    }

    /// The standard folders with the user's choices applied.
    func paths(_ base: AppPaths) -> AppPaths {
        var paths = base
        if let musicFolder { paths.musicFolder = musicFolder }
        if let moviesFolder { paths.moviesFolder = moviesFolder }
        if let tempFolder { paths.partialFiles = tempFolder }
        return paths
    }

    func reset() {
        for key in ["musicFolder", "moviesFolder", "musicOptions", "videoOptions", "parallelJobs", "rateLimit", "proxy",
                    "cookies", "pace", "extraArguments", "tempFolder", "keepPartialFiles", "showMenuBarIcon", "keepRunning", "hotKey",
                    "notifyFinished", "notifyFailed", "quickFormat", "libraryColumns",
                    "musicPreset", "videoPreset", "lastModeForHost", "autoUpdateTools", "toolLocation"] {
            defaults.removeObject(forKey: key)
        }
        let fresh = AppSettings()
        musicFolder = fresh.musicFolder
        moviesFolder = fresh.moviesFolder
        musicOptions = fresh.musicOptions
        videoOptions = fresh.videoOptions
        parallelJobs = fresh.parallelJobs
        rateLimit = fresh.rateLimit
        proxy = fresh.proxy
        cookies = fresh.cookies
        pace = fresh.pace
        extraArguments = fresh.extraArguments
        tempFolder = fresh.tempFolder
        keepPartialFiles = fresh.keepPartialFiles
        showMenuBarIcon = fresh.showMenuBarIcon
        keepRunning = fresh.keepRunning
        hotKey = fresh.hotKey
        notifyFinished = fresh.notifyFinished
        notifyFailed = fresh.notifyFailed
        quickFormat = fresh.quickFormat
    }

    /// Saves real changes only: controls write their value back when Settings opens, and
    /// that must not freeze today's defaults.
    private func store(_ value: Any?, _ key: String, changed: Bool) {
        guard changed else { return }
        defaults.set(value, forKey: key)
        revision += 1
    }

    private static func json(_ value: some Encodable) -> Data? { try? JSONEncoder().encode(value) }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.app.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
