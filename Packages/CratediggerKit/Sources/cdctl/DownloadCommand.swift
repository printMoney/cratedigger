import CratediggerKit
import Foundation

enum CLIError: Error, CustomStringConvertible {
    case notALink(String)
    case unknownFormat(String)

    var description: String {
        switch self {
        case let .notALink(text): "not a link cdctl can download: \(text)"
        case let .unknownFormat(name): "unknown format \(name) (use m4a, original, mp3, alac, flac, mp4 or mkv)"
        }
    }
}

/// The same path as the app: classify → probe (with the preset's own format
/// selection) → plan folder and numbering → engine.
final class CLIDownloader: Sendable {
    struct Plan: Sendable {
        var classification: Classification
        var request: JobRequest
        var probe: ProbeResult
    }

    let paths: AppPaths
    let tools: ToolPaths
    let engine: DownloadEngine
    let probe: ProbeService
    let printer: JobPrinter

    init(paths: AppPaths = .standard(), homebrew: Bool = false, quiet: Bool = false) {
        self.paths = paths
        tools = homebrew ? .homebrew : .managed(in: paths.tools)
        engine = DownloadEngine(settings: EngineSettings(tools: tools, paths: paths, coverHookExecutable: cdctlPath))
        probe = ProbeService(tools: tools)
        let printer = JobPrinter(quiet: quiet)
        self.printer = printer
        let events = engine.events
        Task.detached { for await event in events { printer.handle(event) } }
    }

    func plan(_ text: String, formatName: String?, options base: DownloadOptions = DownloadOptions()) async throws -> Plan {
        guard let classification = URLClassifier.classify(text) else { throw CLIError.notALink(text) }
        var options = base
        let parsed = parseFormat(formatName)
        if let formatName, parsed == nil { throw CLIError.unknownFormat(formatName) }
        // Without --format: the link's own mode (music sites, Releases tabs), else video.
        let format = parsed?.0 ?? Preset.defaultPreset(for: ModeRules.mode(for: classification) ?? .video).format
        if let codec = parsed?.1 { options.losslessCodec = codec }
        let provisional = JobPlanner.request(for: classification, probe: nil, format: format, options: options, paths: paths)
        let context = BuildContext(tools: tools, coverHookExecutable: cdctlPath, tempFolder: paths.caches.path,
                                   hardwareAV1: Capabilities.hardwareAV1)
        let selection = ArgumentBuilder.selectionArguments(for: provisional, context: context)
        let result = try await probe.probe(classification.url, kind: classification.kind, selection: selection)
        let request = JobPlanner.request(for: classification, probe: result, format: format, options: options, paths: paths)
        return Plan(classification: classification, request: request, probe: result)
    }

    func download(_ plan: Plan) async -> DownloadJob? {
        var entryIDs: [String]?
        if case let .collection(collection) = plan.probe { entryIDs = collection.entries.map(\.id) }
        let id = await engine.enqueue(plan.request, title: plan.probe.title, expectedEntryIDs: entryIDs)
        let job = await engine.waitForCompletion(of: id)
        // Let the printer catch up with the last events.
        try? await Task.sleep(for: .milliseconds(300))
        return job
    }
}

/// Prints a few readable lines per job instead of every progress update.
final class JobPrinter: @unchecked Sendable {
    private let lock = NSLock()
    private let quiet: Bool
    private var lastIndex: [UUID: Int] = [:]
    private var lastActivity: [UUID: String] = [:]
    private var lastQuarter: [UUID: Int] = [:]
    private var printedFinished: [UUID: Int] = [:]
    private var printedFailures: [UUID: Int] = [:]

    init(quiet: Bool) { self.quiet = quiet }

    func handle(_ event: EngineEvent) {
        guard !quiet, case let .updated(job) = event else { return }
        lock.withLock {
            if let index = job.currentIndex, index != lastIndex[job.id] {
                lastIndex[job.id] = index
                lastActivity[job.id] = nil
                lastQuarter[job.id] = nil
                print("[\(index)\(job.totalCount.map { " of \($0)" } ?? "")] \(job.currentTitle ?? job.title)")
            }
            if let fraction = job.fraction {
                let quarter = Int(fraction * 4)
                if quarter > 0, quarter != lastQuarter[job.id] {
                    lastQuarter[job.id] = quarter
                    let speed = job.speed.map { String(format: " · %.1f MB/s", $0 / 1_000_000) } ?? ""
                    print("    \(quarter * 25)%\(speed)")
                }
            }
            if let activity = job.activity, activity != lastActivity[job.id] {
                lastActivity[job.id] = activity
                print("    \(activity)…")
            }
            for item in job.finished.dropFirst(printedFinished[job.id] ?? 0) {
                print("    ✓ \(URL(filePath: item.filepath).lastPathComponent)\(item.badge.map { " — \($0)" } ?? "")")
            }
            printedFinished[job.id] = job.finished.count
            for failure in job.failures.dropFirst(printedFailures[job.id] ?? 0) {
                print("    ✗ \(failure.diagnosis.title): \(failure.diagnosis.message)")
            }
            printedFailures[job.id] = job.failures.count
        }
    }
}

func printDiagnosis(_ error: any Error) {
    if case let ProbeError.failed(diagnosis?) = error {
        print("✗ \(diagnosis.title): \(diagnosis.message)")
        if let hint = diagnosis.action.hint ?? diagnosis.action.buttonTitle { print("  → \(hint)") }
    } else {
        print("✗ \(error)")
    }
}

func probeCommand(_ arguments: [String]) async -> Never {
    let parsed = ParsedArguments(arguments, valued: ["--format"])
    guard let link = parsed.words.first else { fail(usage, code: 64) }
    let downloader = CLIDownloader(homebrew: parsed.flags.contains("--homebrew"))
    do {
        let plan = try await downloader.plan(link, formatName: parsed.options["--format"])
        print("link:     \(plan.classification.kindLabel) — \(plan.classification.url.absoluteString)")
        switch plan.probe {
        case let .item(item):
            print("title:    \(item.title)")
            print("by:       \(item.artist ?? item.channel ?? item.uploader ?? "–")")
            if let duration = item.duration { print("duration: \(Int(duration) / 60):\(String(format: "%02d", Int(duration) % 60))") }
            print("format:   \(item.formatID ?? "?") \(item.ext ?? "") \(item.acodec ?? "-")/\(item.vcodec ?? "-")\(item.abr.map { " \(Int($0.rounded())) kbps" } ?? "")\(item.filesize.map { " · \(megabytes($0))" } ?? "")")
            print("badge:    \(QualityVerdict.predict(for: item, format: plan.request.format).badge ?? "–") (\(plan.request.format.displayName))")
        case let .collection(collection):
            print("title:    \(collection.title)")
            print("by:       \(collection.channel ?? collection.uploader ?? "–")")
            print("items:    \(collection.entryCount)")
            for entry in collection.entries.prefix(3) { print("          \(entry.title ?? entry.id)") }
        }
        print("folder:   \(plan.request.destinationFolder)")
        exit(0)
    } catch {
        printDiagnosis(error)
        exit(2)
    }
}

func argsCommand(_ arguments: [String]) async -> Never {
    let parsed = ParsedArguments(arguments, valued: ["--format", "--max", "--cover"])
    guard let link = parsed.words.first else { fail(usage, code: 64) }
    let downloader = CLIDownloader(homebrew: parsed.flags.contains("--homebrew"), quiet: true)
    do {
        let plan = try await downloader.plan(link, formatName: parsed.options["--format"], options: options(from: parsed))
        let context = BuildContext(tools: downloader.tools, coverHookExecutable: cdctlPath,
                                   tempFolder: downloader.paths.partialFolder(forJob: UUID()).path, hardwareAV1: Capabilities.hardwareAV1)
        let args = try ArgumentBuilder.arguments(for: plan.request, context: context)
        print(ArgumentBuilder.commandLine(arguments: args, tools: downloader.tools))
        exit(0)
    } catch {
        printDiagnosis(error)
        exit(2)
    }
}

func options(from parsed: ParsedArguments) -> DownloadOptions {
    var options = DownloadOptions()
    if let max = parsed.options["--max"].flatMap(Int.init) { options.filters.maxDownloads = max }
    if let cover = parsed.options["--cover"].flatMap(CoverMode.init(rawValue:)) { options.cover = cover }
    return options
}

func downloadCommand(_ arguments: [String]) async -> Never {
    let parsed = ParsedArguments(arguments, valued: ["--format", "--max", "--cover"])
    guard let link = parsed.words.first else { fail(usage, code: 64) }
    let downloader = CLIDownloader(homebrew: parsed.flags.contains("--homebrew"))
    let plan: CLIDownloader.Plan
    do {
        plan = try await downloader.plan(link, formatName: parsed.options["--format"], options: options(from: parsed))
    } catch {
        printDiagnosis(error)
        exit(2)
    }
    print("\(plan.classification.kindLabel): \(plan.probe.title) → \(plan.request.destinationFolder)")
    guard let job = await downloader.download(plan) else { fail("the job disappeared") }
    print(summary(job))
    exit(job.state == .done ? (job.failures.isEmpty ? 0 : 1) : 2)
}

func summary(_ job: DownloadJob) -> String {
    var lines = ["\(job.state.rawValue): \(job.finished.count) downloaded"]
    if job.alreadyInArchive > 0 { lines[0] += ", \(job.alreadyInArchive) already in the archive" }
    if job.skipped > 0 { lines[0] += ", \(job.skipped) skipped" }
    if !job.failures.isEmpty { lines[0] += ", \(job.failures.count) failed" }
    if let diagnosis = job.diagnosis { lines.append("  \(diagnosis.title): \(diagnosis.message)") }
    for item in job.finished where item.playable == false {
        lines.append("  ⚠︎ \(URL(filePath: item.filepath).lastPathComponent) won't play in QuickTime; try the Original preset.")
    }
    return lines.joined(separator: "\n")
}
