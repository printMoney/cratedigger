import CratediggerKit
import Foundation
import Observation

/// Preferences that shape new downloads and the engine (Settings ▸ Music, Video,
/// Network, Advanced). Stored in UserDefaults; options as tolerant JSON.
@Observable
final class AppSettings {
    private let defaults = UserDefaults.standard
    /// Bumped on every change; the app reconfigures the engine and probe when it moves.
    private(set) var revision = 0

    /// nil = the standard folder (~/Music/Cratedigger, ~/Movies/Cratedigger).
    var musicFolder: URL? { didSet { defaults.set(musicFolder?.path, forKey: "musicFolder"); revision += 1 } }
    var moviesFolder: URL? { didSet { defaults.set(moviesFolder?.path, forKey: "moviesFolder"); revision += 1 } }
    var musicOptions: DownloadOptions { didSet { save(musicOptions, "musicOptions"); revision += 1 } }
    var videoOptions: DownloadOptions { didSet { save(videoOptions, "videoOptions"); revision += 1 } }
    var parallelJobs: Int { didSet { defaults.set(parallelJobs, forKey: "parallelJobs"); revision += 1 } }
    /// yt-dlp `--limit-rate` value such as "2M"; empty = no limit.
    var rateLimit: String { didSet { defaults.set(rateLimit, forKey: "rateLimit"); revision += 1 } }
    var proxy: String { didSet { defaults.set(proxy, forKey: "proxy"); revision += 1 } }
    var cookies: NetworkOptions.Cookies { didSet { save(cookies, "cookies"); revision += 1 } }
    /// Pauses between items and requests for new downloads (the Options sheet can change one download).
    var pace: Pace { didSet { defaults.set(pace.rawValue, forKey: "pace"); revision += 1 } }
    /// Added to every download (Settings ▸ Advanced).
    var extraArguments: String { didSet { defaults.set(extraArguments, forKey: "extraArguments"); revision += 1 } }
    /// Where unfinished downloads wait; nil = the app's cache folder.
    var tempFolder: URL? { didSet { defaults.set(tempFolder?.path, forKey: "tempFolder"); revision += 1 } }
    /// Cancel keeps partial files, so Retry continues where it stopped.
    var keepPartialFiles: Bool { didSet { defaults.set(keepPartialFiles, forKey: "keepPartialFiles"); revision += 1 } }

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
                    "cookies", "pace", "extraArguments", "tempFolder", "keepPartialFiles",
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
    }

    private func save<T: Encodable>(_ value: T, _ key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: key)
    }

    private static func load<T: Decodable>(_ type: T.Type, _ key: String) -> T? {
        guard let data = UserDefaults.standard.data(forKey: key) else { return nil }
        return try? JSONDecoder().decode(type, from: data)
    }
}
