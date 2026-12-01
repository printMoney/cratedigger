import Foundation

/// Absolute paths of the helper tools.
public struct ToolPaths: Sendable, Hashable, Codable {
    public var ytDlp: String
    public var ffmpeg: String
    public var ffprobe: String
    public var deno: String

    public init(ytDlp: String, ffmpeg: String, ffprobe: String, deno: String) {
        self.ytDlp = ytDlp
        self.ffmpeg = ffmpeg
        self.ffprobe = ffprobe
        self.deno = deno
    }

    /// All tools in one folder (the app's tools folder or /opt/homebrew/bin).
    public static func inFolder(_ folder: String) -> ToolPaths {
        let base = folder.hasSuffix("/") ? String(folder.dropLast()) : folder
        return ToolPaths(ytDlp: "\(base)/yt-dlp", ffmpeg: "\(base)/ffmpeg", ffprobe: "\(base)/ffprobe", deno: "\(base)/deno")
    }
}

/// Machine/app facts the builder needs (kept out of the request so tests stay pure).
public struct BuildContext: Sendable, Hashable {
    public var tools: ToolPaths
    /// Executable that understands `--cover --mode <m> <files…>` (the app or cdctl).
    public var coverHookExecutable: String
    /// `-P temp:` folder for this job's partial files.
    public var tempFolder: String
    /// `VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)` (M3 and later).
    public var hardwareAV1: Bool
    public var network: NetworkOptions

    public init(tools: ToolPaths, coverHookExecutable: String, tempFolder: String, hardwareAV1: Bool = false, network: NetworkOptions = NetworkOptions()) {
        self.tools = tools
        self.coverHookExecutable = coverHookExecutable
        self.tempFolder = tempFolder
        self.hardwareAV1 = hardwareAV1
        self.network = network
    }
}

/// One download job as the user confirmed it.
public struct JobRequest: Sendable, Hashable, Codable {
    public var url: URL
    public var kind: LinkKind
    public var site: Site
    public var format: OutputFormat
    public var options: DownloadOptions
    /// Absolute destination folder (`-P`), chosen and sanitised by the app.
    public var destinationFolder: String
    /// Item count from the probe (number width, pace).
    public var itemCount: Int?
    /// Subscription jobs: literal track/file number and its width.
    public var explicitNumber: Int?
    public var explicitDigits: Int?
    /// Probe says the source is lossless (flac/wav/alac/aiff): keep it lossless.
    public var sourceIsLossless: Bool
    /// Literal file name (no extension) for one item: Download Again and name clashes.
    public var fileName: String?
    /// "Download again": the new file takes this one's place once it is complete, if it is still
    /// the file that was asked about (`replacesStamp`), and only this item does (`replacesID`).
    public internal(set) var replaces: String?
    var replacesStamp: FileStamp?
    var replacesID: String?
    /// Only this item of the page (a page can hold several).
    public var onlyID: String?
    /// Items an earlier run of the same job finished (only for jobs without an archive).
    public var skipIDs: [String]?
    /// The usual names were too long for the disk (see `FilenameTemplates.shorterName`).
    public var shorterNames: Int?
    /// Album, album artist and track number an item keeps when it is downloaded again on its own.
    public var literalTags: [String: String]?

    public init(url: URL, kind: LinkKind, site: Site, format: OutputFormat, options: DownloadOptions = DownloadOptions(),
                destinationFolder: String, itemCount: Int? = nil, explicitNumber: Int? = nil, explicitDigits: Int? = nil,
                sourceIsLossless: Bool = false) {
        self.url = url
        self.kind = kind
        self.site = site
        self.format = format
        self.options = options
        self.destinationFolder = destinationFolder
        self.itemCount = itemCount
        self.explicitNumber = explicitNumber
        self.explicitDigits = explicitDigits
        self.sourceIsLossless = sourceIsLossless
    }

    public var usesArchive: Bool { kind.isCollection || explicitNumber != nil }

    /// A list of lists (Releases, Playlists and Podcasts tabs): its entries are albums or
    /// playlists, so counts and picks are about those, not about tracks.
    public var isListOfLists: Bool {
        guard kind.isCollection else { return false }
        if kind == .artistReleases { return true }
        return switch URLClassifier.classify(url: url).channelTab {
        case .releases?, .playlists?, .podcasts?: true
        default: false
        }
    }

    /// The same download into another folder. Lists keep a sub-folder of their own, and
    /// nothing over there is replaced.
    public func moved(to folder: URL) -> JobRequest {
        var request = self
        let own = URL(filePath: destinationFolder).lastPathComponent
        request.destinationFolder = (kind.isCollection ? folder.appending(path: own, directoryHint: .isDirectory) : folder).path
        request.keepOldFile()
        return request
    }

    public mutating func replace(_ file: String, with itemID: String?, files: FileLookup = .disk) {
        replaces = file
        replacesStamp = files.stamp(file)
        replacesID = itemID
    }

    mutating func keepOldFile() {
        replaces = nil
        replacesStamp = nil
        replacesID = nil
    }

    public var archiveFile: String {
        (destinationFolder.hasSuffix("/") ? destinationFolder : destinationFolder + "/") + AppInfo.archiveFileName
    }
}

public enum ArgumentBuilderError: Error, Equatable, Sendable {
    case invalidExtraArguments
    case unsupportedURL
}

/// The heart of the app: a pure function from a confirmed job to yt-dlp's argv
/// (without the executable). Golden-tested (SPEC §5, Appendix B).
public enum ArgumentBuilder {
    /// Always added: machine-readable progress and item lines (SPEC §7, §11).
    public static let protocolArguments: [String] = [
        // A user's own ~/.config/yt-dlp/config (say "-x --audio-format mp3") would otherwise
        // apply to every job (verified by the M3 review): our recipes must be the whole story.
        "--ignore-config",
        "--newline", "--progress", "--progress-delta", "0.5", "--color", "never",
        "--progress-template", "download:YTDLP_PROGRESS %(progress.{status,downloaded_bytes,total_bytes,total_bytes_estimate,speed,eta,fragment_index,fragment_count})j",
        "--progress-template", "postprocess:YTDLP_PP %(progress.{status,postprocessor})j",
        "--print", "before_dl:YTDLP_ITEM %(.{id,title,playlist_index,n_entries,webpage_url,duration,channel})j",
        "--print", "after_move:YTDLP_DONE %(.{id,title,filepath,ext,acodec,vcodec,format_id,abr})j",
        "--print", "playlist:YTDLP_LIST %(.{id,webpage_url})j",
    ]

    static let tidyTitlePattern = #"(?i)\s*[\(\[](?:official\s+(?:music\s+)?video|official\s+audio|audio|hq|hd|lyrics?|visuali[sz]er)[\)\]]"#
    static let artistSplitRule = #"title:(?P<artist>.+?)\s+[-–—]\s+(?P<title>.+)"#
    static let blankDateRule = ":(?P<meta_date>)"
    static let titleYearRule = #"title:[\(\[](?P<meta_date>(?:19|20)\d{2})[\)\]]"#
    static let releaseYearRule = #"%(release_year)s:(?P<meta_date>\d{4})"#

    public static func arguments(for request: JobRequest, context: BuildContext) throws(ArgumentBuilderError) -> [String] {
        guard let scheme = request.url.scheme?.lowercased(), scheme == "http" || scheme == "https" else {
            throw .unsupportedURL
        }
        let options = request.options
        let numbering = EffectiveNumbering.resolve(options.numbering, kind: request.kind,
                                                   itemCount: request.itemCount, explicitNumber: request.explicitNumber)
        let digits = request.explicitDigits ?? (request.kind == .artistReleases ? 2 : FilenameTemplates.digits(forCount: request.itemCount))
        // A search runs as a bounded "ytsearchN:" query, never the endless results page.
        let search = searchTarget(for: request)
        var args = protocolArguments

        args += ["--ffmpeg-location", context.tools.ffmpeg, "--js-runtimes", "deno:\(context.tools.deno)"]
        args += ["-P", "temp:\(context.tempFolder)", "-P", request.destinationFolder]
        if let name = request.fileName, !request.kind.isCollection {
            args += ["-o", FilenameTemplates.literal(name)]
        } else {
            args += ["-o", FilenameTemplates.template(numbering: numbering, digits: digits, kind: request.kind, options: options,
                                                      shorter: request.shorterNames ?? 0)]
        }
        if request.usesArchive { args += ["--download-archive", request.archiveFile] }
        // "This video" links may carry &list=…: without this yt-dlp downloads the whole list.
        if request.kind == .single || (request.kind == .search && search == nil) { args.append("--no-playlist") }

        args += formatArguments(request, context: context)

        if request.format.mode == .music {
            args += coverArguments(options.cover, context: context)
            args += musicTagArguments(request, numbering: numbering)
            args += literalTagArguments(request.literalTags ?? [:])
            if options.sponsorBlock { args += ["--sponsorblock-remove", "music_offtopic"] }
        } else {
            args += ["--embed-thumbnail", "--convert-thumbnails", "jpg", "--embed-metadata"]
            if !options.embedChapters { args.append("--no-embed-chapters") }
            args += ["-N", "4"]
            let languages = options.subtitles.languages.filter { !$0.isEmpty }
            if !languages.isEmpty {
                args.append("--write-subs")
                if options.subtitles.includeAutomatic { args.append("--write-auto-subs") }
                args += ["--sub-langs", languages.joined(separator: ","), "--embed-subs"]
            }
            if options.sponsorBlock { args += ["--sponsorblock-mark", "all"] }
        }

        var filters = request.kind.isCollection || search != nil ? MatchFilters.expressions(for: options.filters, listOfLists: request.isListOfLists) : []
        if !request.kind.isCollection, let items = MatchFilters.items(only: request.onlyID, skipping: request.skipIDs ?? []) {
            filters = filters.isEmpty ? [items] : filters.map { $0 + "&" + items }
        }
        for filter in filters { args += ["--match-filters", filter] }
        if request.kind.isCollection || search != nil {
            if let max = options.filters.maxDownloads, max > 0 { args += ["--max-downloads", String(max)] }
        }
        // Pace follows what will actually download: 3 of a 5,000-video channel is a small job.
        var paceCount = request.kind.isCollection ? request.itemCount : nil
        if let count = paceCount, let max = options.filters.maxDownloads, max > 0 { paceCount = min(count, max) }
        args += paceArguments(options.pace, itemCount: paceCount)
        args += networkArguments(context.network)

        let extra = options.extraArguments.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            do { args += try ShellQuote.split(extra) } catch { throw .invalidExtraArguments }
        }
        args += ["--", search ?? request.url.absoluteString]
        return args
    }

    /// Fixed values for tags. A bare word in `--parse-metadata` would be read as a field name,
    /// so text goes through a replacement of the whole (first filled) field.
    static func literalTagArguments(_ tags: [String: String]) -> [String] {
        var args: [String] = []
        for (tag, field) in [("album", "album"), ("album_artist", "album_artist")] {
            guard let value = tags[tag]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { continue }
            args += ["--parse-metadata", "title:%(\(field))s", "--replace-in-metadata", field, "(?s)^.*$", value.replacingOccurrences(of: "\\", with: "\\\\")]
        }
        // "243" or "243/243".
        if let track = tags["track"]?.prefix(while: \.isNumber), !track.isEmpty { args += ["--parse-metadata", "\(track):%(track_number)s"] }
        return args
    }

    /// Options whose value is a secret; yt-dlp also takes their unambiguous beginnings ("--passw").
    private static let secretOptions = ["--username", "--password", "--twofactor", "--video-password", "--ap-username", "--ap-password",
                                        "--client-certificate-password", "--add-headers"]
    private static let secretLetters: Set<String> = ["-u", "-p", "-2"]
    private static let proxyOptions: Set<String> = ["--proxy", "--geo-verification-proxy"]

    /// For logs and saved jobs: passwords in proxies, logins and headers stay in memory only.
    public static func redacted(_ arguments: [String]) -> [String] {
        func isSecret(_ option: Substring) -> Bool { option.count > 4 && secretOptions.contains { $0.hasPrefix(option) } }
        var previous = ""
        return arguments.map { argument in
            defer { previous = argument }
            if previous.hasPrefix("--") ? isSecret(previous[...]) : secretLetters.contains(previous) { return "•••" }
            if proxyOptions.contains(previous) { return redactedProxy(argument) }
            if argument.hasPrefix("--"), let equals = argument.firstIndex(of: "=") {
                if isSecret(argument[..<equals]) { return argument[...equals] + "•••" }
                if proxyOptions.contains(String(argument[..<equals])) { return argument[...equals] + redactedProxy(String(argument[argument.index(after: equals)...])) }
            }
            // "-psecret"
            if argument.count > 2, secretLetters.contains(String(argument.prefix(2))) { return argument.prefix(2) + "•••" }
            return redactedLine(argument)
        }
    }

    /// Everything before the last "@": a password may hold an "@" or a "/" itself.
    private static func redactedProxy(_ proxy: String) -> String {
        guard let at = proxy.lastIndex(of: "@") else { return proxy }
        let scheme = proxy.range(of: "://").map { String(proxy[..<$0.upperBound]) } ?? ""
        return scheme + "•••" + proxy[at...]
    }

    /// "http://user:password@host" → "http://•••@host".
    public static func redactedLine(_ line: String) -> String {
        guard line.contains("://"), line.contains("@") else { return line }
        return line.replacingOccurrences(of: #"([A-Za-z][A-Za-z0-9+.\-]*://)[^/?#\s]*@"#, with: "$1•••@", options: .regularExpression)
    }

    /// Default number of results for a search job.
    public static let searchResultCount = 20

    /// `ytsearchN:<query>` for search jobs (from the results-page URL the classifier
    /// produces); nil for everything else. N is the item count, 1…100, default 20.
    public static func searchTarget(for request: JobRequest) -> String? {
        guard request.kind == .search else { return nil }
        return searchTarget(for: request.url, count: request.itemCount ?? searchResultCount)
    }

    /// `ytsearchN:<query>` from a YouTube results-page URL, N clamped to 1…100.
    public static func searchTarget(for url: URL, count: Int) -> String? {
        // YouTube's results URLs are form-encoded: "+" is a space (a real "+" is %2B).
        guard let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                .percentEncodedQueryItems?.first(where: { $0.name == "search_query" })?.value,
              let query = raw.replacingOccurrences(of: "+", with: " ").removingPercentEncoding?
                .trimmingCharacters(in: .whitespacesAndNewlines),
              !query.isEmpty else { return nil }
        return "ytsearch\(min(max(count, 1), 100)):\(query)"
    }

    /// The preset that actually runs: an M4A job for a lossless source becomes ALAC (SPEC §7).
    /// Pass this to `ItemDone.quality(for:)`.
    public static func effectiveFormat(for request: JobRequest) -> OutputFormat {
        request.format == .m4a && request.sourceIsLossless ? .lossless : request.format
    }

    /// Format selection only (`-f`, `-S`, `--merge-output-format`), for the probe
    /// (`yt-dlp -J --no-playlist <these> -- URL`) so its pick matches the download.
    public static func selectionArguments(for request: JobRequest, context: BuildContext) -> [String] {
        let all = formatArguments(request, context: context)
        var result: [String] = []
        var index = 0
        while index < all.count {
            if ["-f", "-S", "--merge-output-format"].contains(all[index]), index + 1 < all.count {
                result += [all[index], all[index + 1]]
                index += 2
            } else {
                index += 1
            }
        }
        return result
    }

    // MARK: - Parts

    static func formatArguments(_ request: JobRequest, context: BuildContext) -> [String] {
        let options = request.options
        let format = effectiveFormat(for: request)
        switch format {
        case .m4a:
            return ["-f", format.formatSelector(), "-x", "--audio-format", "mp3>mp3/m4a", "--audio-quality", "256K"]
        case .originalAudio:
            return ["-f", format.formatSelector(), "-x", "--audio-format", "best"]
        case .mp3:
            return ["-f", format.formatSelector(), "-x", "--audio-format", "mp3",
                    "--audio-quality", options.mp3Quality == .v0 ? "0" : "320K"]
        case .lossless:
            if options.losslessCodec == .flac && !(request.format == .m4a) {
                return ["-f", format.formatSelector(), "-x", "--audio-format", "flac"]
            }
            // yt-dlp 2026.10.26 drops its own -acodec alac: force it (SPEC §7 gotcha).
            return ["-f", format.formatSelector(), "-x", "--audio-format", "alac",
                    "--postprocessor-args", "ExtractAudio+ffmpeg_o:-c:a alac"]
        case .mp4:
            let cap = options.resolutionCap == .none ? "" : "res:\(options.resolutionCap.rawValue),"
            if context.hardwareAV1 {
                // "-S vcodec:av01" alone ranks VP9 above H.264, so a video without AV1 came
                // out as VP9 in MP4, which QuickTime can't play (verified 2026-11-22,
                // jHz9qwFClh4). Leaving VP8/VP9 out keeps the order AV1 > HEVC > H.264.
                return ["--merge-output-format", "mp4", "--remux-video", "mp4",
                        "-f", "bv*[vcodec!^=vp]+ba/b[vcodec!^=vp]/bv*+ba/b",
                        "-S", "\(cap)vcodec:av01,lang,quality,res,fps,hdr:12,acodec:aac"]
            }
            return ["--merge-output-format", "mp4", "--remux-video", "mp4",
                    "-S", "\(cap)vcodec:h264,lang,quality,res,fps,hdr:12,acodec:aac"]
        case .originalVideo:
            var args = ["-f", format.formatSelector(), "--merge-output-format", "mkv"]
            if options.resolutionCap != .none { args += ["-S", "res:\(options.resolutionCap.rawValue)"] }
            return args
        }
    }

    static func coverArguments(_ mode: CoverMode, context: BuildContext) -> [String] {
        var args = ["--embed-thumbnail", "--convert-thumbnails", "jpg"]
        guard mode != .original else { return args }
        // The exec command goes through a shell and through yt-dlp's template engine:
        // single-quote the executable and double any "%".
        let executable = context.coverHookExecutable.replacingOccurrences(of: "%", with: "%%")
        let quoted = "'" + executable.replacingOccurrences(of: "'", with: "'\\''") + "'"
        args += ["--exec", "before_dl:\(quoted) --cover --mode \(mode.rawValue) %(thumbnails.:.filepath)#q"]
        return args
    }

    static func musicTagArguments(_ request: JobRequest, numbering: EffectiveNumbering) -> [String] {
        let options = request.options
        var args = ["--embed-metadata"]
        if options.tidyTitles { args += ["--replace-in-metadata", "title", tidyTitlePattern, ""] }
        args += ["--parse-metadata", artistSplitRule, "--parse-metadata", blankDateRule]
        if options.yearFromTitle { args += ["--parse-metadata", titleYearRule] }
        args += ["--parse-metadata", releaseYearRule]

        switch numbering {
        case .chronological: args += ["--parse-metadata", "%(n_entries+1-playlist_index)d:%(track_number)s"]
        case .playlistOrder: args += ["--parse-metadata", "%(playlist_index)d:%(track_number)s"]
        case .explicit(let number): args += ["--parse-metadata", "\(number):%(track_number)s"]
        case .none, .uploadDate: break
        }

        let isYouTube = request.site == .youtube || request.site == .youtubeMusic
        let channelField = isYouTube ? "%(channel)s" : "%(channel,uploader)s"
        switch request.kind {
        case .channel where options.albumFromChannel:
            args += ["--parse-metadata", "\(channelField):%(album)s", "--parse-metadata", "\(channelField):%(album_artist)s"]
        case .single where request.explicitNumber != nil && options.albumFromChannel:
            args += ["--parse-metadata", "\(channelField):%(album)s", "--parse-metadata", "\(channelField):%(album_artist)s"]
        case .playlist:
            // A curated playlist is one album named after it (SPEC §10.5), even when
            // its tracks carry their own album tags.
            args += ["--parse-metadata", "%(playlist_title)s:%(album)s",
                     "--parse-metadata", "%(playlist_uploader,uploader)s:%(album_artist)s"]
            if isYouTube {
                args += ["--replace-in-metadata", "album", " - (?:Videos|Shorts|Live|Releases|Playlists)$", "",
                         "--replace-in-metadata", "album_artist", " - Topic$", ""]
            }
        case .album, .artistReleases:
            args += ["--parse-metadata", "%(album,playlist_title)s:%(album)s",
                     "--parse-metadata", "%(album_artist,playlist_uploader,uploader)s:%(album_artist)s"]
            if isYouTube {
                args += ["--replace-in-metadata", "album", " - (?:Videos|Shorts|Live|Releases|Playlists)$", "",
                         "--replace-in-metadata", "album_artist", " - Topic$", ""]
            }
        default:
            break
        }
        if options.descriptionInComment {
            args += ["--parse-metadata", "description:(?s)(?P<meta_comment>.+)"]
        } else if usesVorbisComments(request) {
            // Ogg/Opus/FLAC tags have one DESCRIPTION field for both "comment" and
            // "description", and the description won (smoke run, 2026-11-22): drop it so
            // the comment stays the source URL (SPEC §10).
            args += ["--parse-metadata", ":(?P<meta_description>)", "--parse-metadata", ":(?P<meta_synopsis>)"]
        }
        if options.clearGenre { args += ["--parse-metadata", ":(?P<meta_genre>)"] }
        return args
    }

    /// Presets whose output can be Opus, Vorbis or FLAC (Vorbis-comment tags).
    static func usesVorbisComments(_ request: JobRequest) -> Bool {
        switch effectiveFormat(for: request) {
        case .originalAudio: true
        case .lossless: request.format == .lossless && request.options.losslessCodec == .flac
        default: false
        }
    }

    static func paceArguments(_ pace: Pace, itemCount: Int?) -> [String] {
        var effective = pace
        if pace == .automatic { effective = (itemCount ?? 0) > 50 ? .balanced : .fast }
        switch effective {
        case .balanced: return ["--sleep-requests", "1", "--sleep-interval", "3", "--max-sleep-interval", "8"]
        case .gentle: return ["-t", "sleep"]
        case .fast, .automatic: return []
        }
    }

    public static func networkArguments(_ network: NetworkOptions) -> [String] {
        var args: [String] = []
        // A value yt-dlp would refuse must not stop every download (Settings marks it).
        if let rate = network.rateLimit.flatMap(InputCheck.rateLimit) { args += ["--limit-rate", rate] }
        if let proxy = network.proxy.flatMap(InputCheck.proxy) { args += ["--proxy", proxy] }
        switch network.cookies {
        case .none: break
        case let .browser(name) where !NetworkOptions.supportedBrowsers.contains(name.lowercased()): break
        case .browser(let name): args += ["--cookies-from-browser", name]
        case .file(let path): args += ["--cookies", path]
        }
        return args
    }

    /// "Requested format is not available": the arguments for one relaxed retry (SPEC §13).
    /// Appends "/b" to the `-f` selector, or "/ba*/b*" (anything with audio, then anything)
    /// when it already falls back to "b". Nil when there is nothing (more) to relax,
    /// e.g. the MP4 preset sorts with `-S` and has no `-f`.
    public static func relaxingFormat(_ arguments: [String]) -> [String]? {
        let end = arguments.firstIndex(of: "--") ?? arguments.endIndex
        guard let flag = arguments[..<end].firstIndex(of: "-f"), flag + 1 < end else { return nil }
        let selector = arguments[flag + 1]
        guard !selector.hasSuffix("/b*") else { return nil }
        var relaxed = arguments
        relaxed[flag + 1] = selector == "b" || selector.hasSuffix("/b") ? selector + "/ba*/b*" : selector + "/b"
        return relaxed
    }

    /// "Copy command": the exact line, shell-quoted, with absolute tool paths.
    public static func commandLine(arguments: [String], tools: ToolPaths) -> String {
        ShellQuote.commandLine([tools.ytDlp] + arguments)
    }
}
