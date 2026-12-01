import Foundation

/// Asks yt-dlp what a link contains before downloading (SPEC §11 "Probe"):
/// single items with `-J --no-playlist` and the preset's own format selection
/// (so the badge is exact), collections with `--flat-playlist -J`. Results are
/// cached for 10 minutes.
public actor ProbeService {
    public nonisolated let tools: ToolPaths
    /// Cookies and proxy apply to probes too: an age-restricted or members-only link
    /// can't even be looked at without them (M3 review).
    public nonisolated let network: NetworkOptions
    let lifetime: TimeInterval
    let now: @Sendable () -> Date
    private var cache: [String: (date: Date, result: ProbeResult)] = [:]
    /// yt-dlp's full answer for single items, to ask it for the file name without the network.
    private var answers: [String: String] = [:]
    private var answerOrder: [String] = []

    public init(tools: ToolPaths, network: NetworkOptions = NetworkOptions(), cacheLifetime: TimeInterval = 600,
                now: @escaping @Sendable () -> Date = { Date() }) {
        self.tools = tools
        self.network = network
        self.lifetime = cacheLifetime
        self.now = now
    }

    /// The probe's argument list (without the executable).
    public static func arguments(for url: URL, kind: LinkKind, selection: [String], tools: ToolPaths,
                                 network: NetworkOptions = NetworkOptions()) -> [String] {
        var args = ["--ignore-config", "--js-runtimes", "deno:\(tools.deno)", "--ffmpeg-location", tools.ffmpeg, "--color", "never"]
        var target = url.absoluteString
        switch kind {
        case .single:
            args += ["-J", "--no-playlist"] + selection
        case .unknown:
            args += ["-J", "--flat-playlist"] + selection
        case .search:
            args += ["-J", "--flat-playlist"]
            target = ArgumentBuilder.searchTarget(for: url, count: ArgumentBuilder.searchResultCount) ?? target
        case .playlist, .album, .channel, .artistReleases:
            args += ["-J", "--flat-playlist"]
        }
        return args + ArgumentBuilder.networkArguments(network) + ["--", target]
    }

    /// Lists report their title and how many items were found so far.
    public func probe(_ url: URL, kind: LinkKind, selection: [String] = [],
                      progress: (@Sendable (ProbeProgress) -> Void)? = nil) async throws -> ProbeResult {
        let args = Self.arguments(for: url, kind: kind, selection: selection, tools: tools, network: network)
        let key = args.joined(separator: "\u{1F}")
        if let hit = cache[key], now().timeIntervalSince(hit.date) < lifetime { return hit.result }
        if kind.isCollection {
            let list = try await probeList(url, arguments: args, progress: progress ?? { _ in })
            cache[key] = (now(), .collection(list))
            return .collection(list)
        }
        // A page that turns out to be a big list takes a while.
        let timeout: Duration = kind == .single ? .seconds(180) : .seconds(900)
        let result = try await ProcessRunner.run(URL(filePath: tools.ytDlp).resolvingSymlinksInPath(), arguments: args,
                                                 environment: JobRunner.environment(for: tools), timeout: timeout)
        guard result.succeeded else {
            throw ProbeError.failed(ErrorInterpreter.diagnose(lines: LineProtocolParser.lines(in: result.errorOutput)))
        }
        let parsed = try ProbeParser.parse(Data(result.output.utf8))
        if case let .collection(collection) = parsed, collection.entryCount == 0, collection.entries.isEmpty {
            // yt-dlp answers an empty list (e.g. a "Topic" channel's uploads) without an error.
            throw ProbeError.failed(Diagnosis(kind: .other, line: "ERROR: Nothing to download: this list is empty."))
        }
        cache[key] = (now(), parsed)
        if case .item = parsed { remember(result.output, for: url.absoluteString) }
        return parsed
    }

    /// A list in two parts, about as many requests as one full listing: its title and picture
    /// right away (`-I 0` lists nothing), and the entries as they are found.
    private func probeList(_ url: URL, arguments: [String], progress: @escaping @Sendable (ProbeProgress) -> Void) async throws -> ProbeCollection {
        let state = ListState(progress)
        let end = arguments.lastIndex(of: "--") ?? arguments.endIndex
        let headArguments = Array(arguments[..<end]) + ["-I", "0"] + Array(arguments[end...])
        let executable = URL(filePath: tools.ytDlp).resolvingSymlinksInPath()
        let environment = JobRunner.environment(for: tools)
        async let head: ProbeCollection? = {
            guard let result = try? await ProcessRunner.run(executable, arguments: headArguments, environment: environment, timeout: .seconds(120)),
                  result.succeeded, case let .collection(list)? = try? ProbeParser.parse(Data(result.output.utf8)) else { return nil }
            state.head(list)
            return list
        }()
        let entries = try await scan(url) { state.found($0) }
        guard !entries.isEmpty else {
            // yt-dlp answers an empty list (e.g. a "Topic" channel's uploads) without an error.
            throw ProbeError.failed(Diagnosis(kind: .other, line: "ERROR: Nothing to download: this list is empty."))
        }
        var list: ProbeCollection
        if let head = await head {
            list = head
        } else {
            // The title names the folder: ask for it the slow way, or say what is wrong.
            let whole = try await ProcessRunner.run(executable, arguments: arguments, environment: environment, timeout: .seconds(900))
            guard whole.succeeded, case let .collection(answer) = try ProbeParser.parse(Data(whole.output.utf8)) else {
                throw ProbeError.failed(ErrorInterpreter.diagnose(lines: LineProtocolParser.lines(in: whole.errorOutput)))
            }
            list = answer
            state.head(answer)
        }
        list.entries = entries
        list.entryCount = entries.count
        list.hasNestedPlaylists = entries.contains { $0.url?.absoluteString.contains("/playlist?list=") == true }
        return list
    }

    /// Title and count for "Scanning… 340 found" (both parts report into it).
    private final class ListState: @unchecked Sendable {
        private let lock = NSLock()
        private var progress = ProbeProgress()
        private let report: @Sendable (ProbeProgress) -> Void

        init(_ report: @escaping @Sendable (ProbeProgress) -> Void) { self.report = report }

        func head(_ list: ProbeCollection) { update { $0.head = list } }

        func found(_ count: Int) { if count == 1 || count % 20 == 0 { update { $0.found = count } } }

        private func update(_ change: (inout ProbeProgress) -> Void) {
            let now = lock.withLock {
                change(&progress)
                return progress
            }
            report(now)
        }
    }

    private func remember(_ answer: String, for url: String) {
        answers[url] = answer
        answerOrder.removeAll { $0 == url }
        answerOrder.append(url)
        while answerOrder.count > 200 { answers[answerOrder.removeFirst()] = nil }
    }

    /// The path yt-dlp will give this single item (the extension may still change when it is
    /// converted). Uses the probe's answer, so nothing is loaded; nil when there is none.
    public func predictedFile(for request: JobRequest, context: BuildContext) async -> String? {
        guard !request.kind.isCollection, let answer = answers[request.url.absoluteString] else { return nil }
        var context = context
        context.network = NetworkOptions() // no cookies (Keychain) or proxy just for a name
        var request = request
        request.options.sponsorBlock = false // it would ask the SponsorBlock server
        guard var args = try? ArgumentBuilder.arguments(for: request, context: context), let end = args.lastIndex(of: "--") else { return nil }
        let file = FileManager.default.temporaryDirectory.appending(path: "cratedigger-info-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        guard (try? Data(answer.utf8).write(to: file)) != nil else { return nil }
        args = Array(args[..<end]) + ["--load-info-json", file.path, "--simulate", "--print", "filename"]
        let result = try? await ProcessRunner.run(URL(filePath: tools.ytDlp).resolvingSymlinksInPath(), arguments: args,
                                                  environment: JobRunner.environment(for: tools), timeout: .seconds(30))
        guard let result, result.succeeded else { return nil }
        return result.output.split(whereSeparator: \.isNewline).map(String.init).last { $0.hasPrefix("/") }
    }

    public func clearCache() {
        cache.removeAll()
    }

    /// Streams a large collection's entries as they are found ("Scanning… 340 found").
    public func scan(_ url: URL, onFound: @escaping @Sendable (Int) -> Void) async throws -> [ProbeEntry] {
        let args = ["--ignore-config", "--flat-playlist", "--lazy-playlist", "--print", "%(.{id,title,duration,url})j",
                    "--js-runtimes", "deno:\(tools.deno)", "--color", "never"]
            + ArgumentBuilder.networkArguments(network) + ["--", url.absoluteString]
        return try await Self.streamEntries(args, tools: tools, onFound: onFound)
    }

    static func streamEntries(_ args: [String], tools: ToolPaths, onFound: @escaping @Sendable (Int) -> Void) async throws -> [ProbeEntry] {
        let collector = EntryCollector()
        let handle = ProcessHandle()
        let exit = try await withTaskCancellationHandler {
            try await JobRunner.run(executable: URL(filePath: tools.ytDlp).resolvingSymlinksInPath(), arguments: args,
                                    environment: JobRunner.environment(for: tools), handle: handle) { line in
                if let count = collector.accept(line) { onFound(count) }
            }
        } onCancel: {
            handle.forceStop()
        }
        try Task.checkCancellation()
        let (entries, errors) = collector.result()
        // --break-on-existing and --max-downloads end with 101, which counts as success.
        // Anything else is a failure, even with a partial list: numbering from half a
        // list would be wrong.
        if !exit.succeeded { throw ProbeError.failed(ErrorInterpreter.diagnose(lines: errors)) }
        return entries
    }

    final class EntryCollector: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [ProbeEntry] = []
        private var errors: [String] = []

        /// Returns the new count when the line was an entry.
        func accept(_ line: String) -> Int? {
            if line.hasPrefix("{"), let data = line.data(using: .utf8),
               let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any], let entry = ProbeParser.entry(json) {
                return lock.withLock {
                    entries.append(entry)
                    return entries.count
                }
            }
            if LogLine(line).level != .info { lock.withLock { errors.append(line) } }
            return nil
        }

        func result() -> ([ProbeEntry], [String]) { lock.withLock { (entries, errors) } }
    }
}

/// Subscriptions (SPEC §8): find uploads newer than the archive cheaply. yt-dlp lists
/// the channel newest-first and stops at the first archived item; the result is
/// returned oldest-first, ready to number. Only valid after the initial sync completed.
public enum SubscriptionCheck {
    public static func arguments(for url: URL, archive: String, tools: ToolPaths, network: NetworkOptions = NetworkOptions()) -> [String] {
        ["--ignore-config", "--flat-playlist", "--lazy-playlist", "--download-archive", archive, "--break-on-existing",
         "--print", "%(.{id,title,url,duration})j", "--js-runtimes", "deno:\(tools.deno)", "--color", "never"]
            + ArgumentBuilder.networkArguments(network) + ["--", url.absoluteString]
    }

    public static func newItems(at url: URL, archive: String, tools: ToolPaths, network: NetworkOptions = NetworkOptions()) async throws -> [ProbeEntry] {
        let entries = try await ProbeService.streamEntries(arguments(for: url, archive: archive, tools: tools, network: network),
                                                           tools: tools) { _ in }
        return entries.reversed()
    }
}

/// Turns a recognised link plus its probe into a download job (SPEC §5: the app decides folders).
public enum JobPlanner {
    public static func request(for classification: Classification, probe: ProbeResult?, format: OutputFormat,
                               options: DownloadOptions = DownloadOptions(), paths: AppPaths) -> JobRequest {
        var kind = classification.kind
        var itemCount: Int?
        var collectionName: String?
        var lossless = false
        switch probe {
        case let .item(item)?:
            if kind == .unknown { kind = .single }
            lossless = item.isLossless
        case let .collection(collection)?:
            itemCount = collection.entryCount
            collectionName = kind == .channel ? (collection.channel ?? collection.uploader ?? collection.title) : collection.title
            // archive.org items, generic pages: a list of several things is a playlist.
            if kind == .unknown { kind = collection.entryCount > 1 ? .playlist : .single }
        case nil:
            break
        }
        let base = format.mode == .music ? paths.musicFolder : paths.moviesFolder
        let folder = FolderNaming.destination(base: base, kind: kind, collectionName: collectionName)
        return JobRequest(url: classification.url, kind: kind, site: classification.site, format: format, options: options,
                          destinationFolder: folder.path, itemCount: itemCount, sourceIsLossless: lossless)
    }
}
