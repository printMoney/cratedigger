import Foundation
import Testing
@testable import CratediggerKit

/// A stand-in app: probes wait until the test answers them.
@MainActor
final class FakeHost: SmartFieldHost {
    struct Probe {
        var url: URL
        var kind: LinkKind
        var selection: [String]
        var progress: @MainActor @Sendable (ProbeProgress) -> Void
        var answer: CheckedContinuation<ProbeResult, any Error>
    }

    var readyToDownload = true
    var paths = AppPaths.rooted(at: URL(filePath: "/home", directoryHint: .isDirectory))
    var music = DownloadOptions()
    var video = DownloadOptions()
    var probes: [Probe] = []
    /// Answers at once when set.
    var instant: ((URL) throws -> ProbeResult)?
    var added: [[PlannedDownload]] = []
    var accept = true
    var duringAdd: (() -> Void)?
    var unreadable: [URL] = []

    func defaultOptions(for mode: MediaMode) -> DownloadOptions { mode == .music ? music : video }
    func selectionArguments(for request: JobRequest) -> [String] { ["-f", request.format.rawValue] }

    func probe(_ url: URL, kind: LinkKind, selection: [String],
               progress: @escaping @MainActor @Sendable (ProbeProgress) -> Void) async throws -> ProbeResult {
        if let instant { return try instant(url) }
        return try await withCheckedThrowingContinuation {
            probes.append(Probe(url: url, kind: kind, selection: selection, progress: progress, answer: $0))
        }
    }

    func add(_ planned: [PlannedDownload]) async -> Bool {
        added.append(planned)
        duringAdd?()
        return accept
    }

    func report(unreadable: [(url: URL, diagnosis: Diagnosis)]) { self.unreadable = unreadable.map(\.url) }
}

@Suite("SmartField")
@MainActor
struct SmartFieldTests {
    let host = FakeHost()
    let field: SmartField

    init() {
        let file = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/field-\(UUID().uuidString)")
        field = SmartField(defaults: UserDefaults(suiteName: file.path)!, debounce: .zero)
        field.host = host
    }

    static let video = "https://www.youtube.com/watch?v=BHcfpV8vUZU"
    static let channel = "https://www.youtube.com/@x/videos"

    private func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("waited too long: \(what)")
    }

    private func settle() async throws { try await Task.sleep(for: .milliseconds(60)) }

    private func item(_ id: String = "BHcfpV8vUZU", categories: [String] = [], ext: String = "m4a") -> ProbeResult {
        var item = ProbeItem(id: id, title: "Song \(id)")
        item.categories = categories
        item.ext = ext
        return .item(item)
    }

    private func list(_ count: Int, channel: String? = nil) -> ProbeResult {
        var list = ProbeCollection(id: "L", title: "List - Videos", entryCount: count, entries: (0..<count).map { ProbeEntry(id: "c\($0)") })
        list.channel = channel
        return .collection(list)
    }

    private func paste(_ text: String, answer: ProbeResult) async throws {
        let before = host.probes.count
        field.text = text
        try await wait("probe") { host.probes.count > before }
        host.probes[before].answer.resume(returning: answer)
        try await wait("ready") { if case .ready = field.detection { true } else { false } }
    }

    private var isFailed: Bool { if case .failed = field.detection { true } else { false } }

    // MARK: 7 stale results

    @Test func aResultOrErrorOfAnOlderProbeChangesNothing() async throws {
        field.text = Self.video
        try await wait("first probe") { host.probes.count == 1 }
        field.format = .originalAudio // the other mode's preset: nothing to look at again
        field.setMode(.music) // switched while it is still being looked at
        try await wait("second probe") { host.probes.count == 2 }
        field.setMode(.video)
        try await wait("third probe") { host.probes.count == 3 }
        field.setMode(.music)
        try await wait("newest probe") { host.probes.count == 4 }
        #expect(host.probes.map(\.selection) == [["-f", "mp4"], ["-f", "originalAudio"], ["-f", "mp4"], ["-f", "originalAudio"]])
        let newest = 3
        host.probes[newest].answer.resume(returning: item(ext: "webm"))
        try await wait("ready") { if case .ready = field.detection { true } else { false } }
        for old in host.probes[..<newest] { old.answer.resume(throwing: ProbeError.failed(nil)) }
        try await settle()
        guard case let .ready(_, .item(shown)) = field.detection else { return #expect(Bool(false), "must stay ready: \(field.detection)") }
        #expect(shown.ext == "webm")
    }

    @Test func changingThePresetLooksAgainButListsAreTheSameForAll() async throws {
        try await paste("https://soundcloud.com/a/b", answer: item())
        #expect(field.mode == .music && host.probes.count == 1)
        field.musicFormat = .mp3 // as Settings does
        try await wait("second probe") { host.probes.count == 2 }
        #expect(host.probes[1].selection == ["-f", "mp3"])
        host.probes[1].answer.resume(returning: item())
        field.reset()
        try await paste(Self.channel, answer: list(5))
        let count = host.probes.count
        field.musicFormat = .m4a
        field.setMode(.music)
        try await settle()
        #expect(host.probes.count == count)
    }

    // MARK: 6 picks and edits

    @Test func picksAndEditsSurviveModeSwitchesSpacesAndTheProbe() async throws {
        field.text = Self.channel
        try await wait("probe") { host.probes.count == 1 }
        field.options.extraArguments = "--edited-while-looking"
        field.options.filters.maxDownloads = 3
        host.probes[0].answer.resume(returning: list(5, channel: "Somebody - Topic")) // flips to Music
        try await wait("ready") { if case .ready = field.detection { true } else { false } }
        #expect(field.mode == .music && field.options.extraArguments == "--edited-while-looking" && field.options.filters.maxDownloads == 3)
        field.options.filters.selectedIDs = ["c1", "c2"]
        field.options.tidyTitles.toggle()
        let tidy = field.options.tidyTitles
        field.setMode(.video)
        #expect(field.options.filters.selectedIDs == ["c1", "c2"])
        field.setMode(.music)
        #expect(field.options.filters.selectedIDs == ["c1", "c2"] && field.options.tidyTitles == tidy)
        field.text = Self.channel + " "
        try await settle()
        #expect(field.options.filters.selectedIDs == ["c1", "c2"] && host.probes.count == 1)
        // Another link starts fresh.
        field.text = Self.video
        try await wait("probe") { host.probes.count == 2 }
        #expect(field.options.filters.isEmpty && field.options.extraArguments == "")
        host.probes[1].answer.resume(returning: item())
    }

    @Test func cancellingTheQuestionKeepsTheLinkAndEveryChoice() async throws {
        try await paste(Self.channel, answer: list(5))
        field.options.filters.selectedIDs = ["c1"]
        field.customBaseFolder = URL(filePath: "/elsewhere", directoryHint: .isDirectory)
        host.accept = false
        field.download()
        try await wait("asked") { host.added.count == 1 && !field.isAdding }
        #expect(field.text == Self.channel && field.options.filters.selectedIDs == ["c1"] && field.customBaseFolder != nil)
        host.accept = true
        field.download()
        try await wait("added") { host.added.count == 2 && !field.isAdding }
        #expect(host.added[1][0].request.options.filters.selectedIDs == ["c1"])
        #expect(host.added[1][0].request.destinationFolder.hasPrefix("/elsewhere"))
        #expect(field.text.isEmpty && field.detection == .idle && field.customBaseFolder == nil)
    }

    @Test func nothingPickedMeansNothingToDownload() async throws {
        try await paste(Self.channel, answer: list(3))
        field.options.filters.selectedIDs = []
        #expect(!field.canDownload)
        field.options.filters.selectedIDs = nil
        #expect(field.canDownload)
    }

    // MARK: 4 and 5 several links

    @Test func aBatchUsesTheSettingsTheSharedPresetAndTheChosenFolder() async throws {
        host.music.pace = .gentle
        host.music.extraArguments = "--from-settings"
        // A video channel with choices first: none of them may leak into the batch.
        try await paste(Self.channel, answer: list(5))
        field.options.filters.maxDownloads = 3
        field.options.filters.selectedIDs = ["c1"]
        field.customBaseFolder = URL(filePath: "/leftover", directoryHint: .isDirectory)
        host.instant = { _ in self.item() }
        field.text = "https://soundcloud.com/a/b https://soundcloud.com/a/c"
        try await wait("links") { if case .links = field.detection { true } else { false } }
        #expect(field.mode == .music && field.customBaseFolder == nil && field.destinationFolder == "/home/Music")
        field.customBaseFolder = URL(filePath: "/chosen", directoryHint: .isDirectory)
        field.download()
        try await wait("added") { host.added.count == 1 && !field.isAdding }
        let requests = host.added[0].map(\.request)
        #expect(requests.count == 2 && requests.allSatisfy { $0.format == .m4a && $0.destinationFolder == "/chosen" })
        #expect(requests.allSatisfy { $0.options.pace == .gentle && $0.options.extraArguments == "--from-settings" && $0.options.filters.isEmpty })
        #expect(field.text.isEmpty)
    }

    @Test func onlyUnreadableLinksStayInTheField() async throws {
        host.instant = { url in
            if url.absoluteString.contains("bad") { throw ProbeError.failed(Diagnosis(kind: .notFound, line: "ERROR: HTTP Error 404: Not Found")) }
            return self.item()
        }
        field.text = "https://soundcloud.com/a/b https://soundcloud.com/a/bad https://soundcloud.com/a/c"
        try await wait("links") { if case .links = field.detection { true } else { false } }
        field.download()
        try await wait("added") { host.added.count == 1 && !field.isAdding }
        #expect(host.added[0].count == 2 && host.unreadable.map(\.absoluteString) == ["https://soundcloud.com/a/bad"])
        #expect(field.text == "https://soundcloud.com/a/bad")
        try await wait("shown") { isFailed }
    }

    @Test func textTypedWhileABatchIsAddedStaysAndCancelKeepsAllLinks() async throws {
        host.instant = { _ in self.item() }
        host.accept = false
        let links = "https://soundcloud.com/a/b https://soundcloud.com/a/c"
        field.text = links
        try await wait("links") { if case .links = field.detection { true } else { false } }
        field.download()
        try await wait("cancelled") { host.added.count == 1 && !field.isAdding }
        #expect(field.text == links)
        host.accept = true
        host.duringAdd = { self.field.text = Self.video }
        field.download()
        try await wait("added") { host.added.count == 2 && !field.isAdding }
        #expect(field.text == Self.video)
    }

    @Test func theSameLinkTwiceIsOneLink() async throws {
        field.text = "\(Self.video) \(Self.video)"
        try await wait("probe") { host.probes.count == 1 }
        host.probes[0].answer.resume(returning: item())
    }

    // MARK: 14 memory, tabs, playlists, scanning

    @Test func theModeOfADownloadIsRememberedForTheSite() async throws {
        field.text = Self.video
        try await wait("probe") { host.probes.count == 1 }
        #expect(field.mode == .video)
        host.probes[0].answer.resume(returning: item(categories: ["Music"])) // the probe decides: look again as music
        try await wait("music probe") { host.probes.count == 2 }
        host.probes[1].answer.resume(returning: item(categories: ["Music"]))
        try await wait("ready") { field.canDownload && field.mode == .music }
        field.download()
        try await wait("added") { host.added.count == 1 && !field.isAdding }
        let next = host.probes.count
        field.text = Self.channel
        try await wait("probe") { host.probes.count > next }
        #expect(field.mode == .music)
        host.probes[next].answer.resume(returning: list(2))
    }

    @Test func channelTabsAndWholePlaylistsAreOneClickAway() async throws {
        try await paste(Self.channel, answer: list(5))
        #expect(field.channelTabs?.selected == .videos)
        field.options.filters.selectedIDs = ["c1"]
        let next = host.probes.count
        field.choose(tab: .releases)
        try await wait("probe") { host.probes.count > next }
        #expect(host.probes[next].url.absoluteString == "https://www.youtube.com/@x/releases")
        #expect(field.options.filters.selectedIDs == nil && field.mode == .music && field.channelTabs?.selected == .releases)
        host.probes[next].answer.resume(returning: list(2))
        field.reset()

        let inList = Self.video + "&list=PLabc123"
        let third = host.probes.count
        field.text = inList
        try await wait("probe") { host.probes.count == third + 1 }
        host.probes[third].answer.resume(returning: item())
        try await wait("count probe") { host.probes.count == third + 2 }
        #expect(field.isWholePlaylist == false)
        host.probes[third + 1].answer.resume(returning: list(34))
        try await wait("count") { field.playlistCount == 34 }
        field.choose(wholePlaylist: true)
        try await wait("list probe") { host.probes.count == third + 3 }
        #expect(host.probes[third + 2].kind == .playlist && field.isWholePlaylist == true)
        host.probes[third + 2].answer.resume(returning: list(34))
        try await wait("ready") { if case .ready(_, .collection) = field.detection { true } else { false } }
        #expect(field.plannedRequest?.kind == .playlist)
        field.choose(wholePlaylist: false)
        try await wait("back") { host.probes.count == third + 4 }
        #expect(field.isWholePlaylist == false)
        host.probes[third + 3].answer.resume(returning: item())
    }

    @Test func scanningShowsTheTitleAndHowManyWereFound() async throws {
        field.text = Self.channel
        try await wait("probe") { host.probes.count == 1 }
        host.probes[0].progress(ProbeProgress(head: ProbeCollection(id: "L", title: "X", entryCount: 0), found: 340))
        #expect(field.progress?.found == 340 && field.progress?.head?.title == "X")
        host.probes[0].answer.resume(returning: list(341))
        try await wait("ready") { if case .ready = field.detection { true } else { false } }
        #expect(field.progress == nil)
    }

    @Test func clearingForgetsEverythingAndAFailedLinkCanBeTriedAgain() async throws {
        field.text = Self.video
        try await wait("probe") { host.probes.count == 1 }
        host.probes[0].answer.resume(throwing: ProbeError.failed(Diagnosis(kind: .outdated, line: "ERROR: HTTP Error 403: Forbidden")))
        try await wait("failed") { isFailed }
        guard case let .failed(_, diagnosis) = field.detection else { return }
        #expect(diagnosis.action == .updateYtDlp)
        field.tryAgain()
        try await wait("again") { host.probes.count == 2 }
        field.text = ""
        try await wait("idle") { field.detection == .idle }
        host.probes[1].answer.resume(returning: item())
        try await settle()
        #expect(field.detection == .idle)
    }
}

@Suite("Intake")
struct IntakeTests {
    private func plan(_ url: String, format: OutputFormat = .m4a, probe: ProbeResult? = nil, kind: LinkKind = .single) throws -> PlannedDownload {
        PlannedDownload(request: JobRequest(url: try #require(URL(string: url)), kind: kind, site: .youtube, format: format, destinationFolder: "/m"), probe: probe)
    }

    @Test func allQuestionsOfABatchComeTogether() throws {
        func done(_ url: String, state: DownloadJob.State) throws -> DownloadJob {
            var job = DownloadJob(request: try plan(url).request, title: "X")
            job.state = state
            if state == .done { job.finished = [FinishedItem(id: "a", title: "A", filepath: "/m/a.m4a", isReencode: false)] }
            return job
        }
        let queued = try done("https://x.test/queued", state: .queued)
        let jobs = [queued, try done("https://x.test/1", state: .done), try done("https://x.test/2", state: .done)]
        let review = Intake.review([try plan("https://x.test/1"), try plan("https://x.test/new"), try plan("https://x.test/2"),
                                    try plan("https://x.test/new"), try plan("https://x.test/queued"), try plan("https://x.test/1", format: .mp3)], jobs: jobs)
        #expect(review.again.map(\.planned.request.url.lastPathComponent) == ["1", "2"])
        #expect(review.ready.map { "\($0.request.url.lastPathComponent) \($0.request.format)" } == ["new m4a", "1 mp3"])
        #expect(review.inQueue == [queued.id])
    }

    @Test func estimatesFollowWhatWillReallyDownload() throws {
        let entries = (0..<5).map { ProbeEntry(id: "c\($0)", title: $0 == 0 ? "Live set" : "Song", duration: 200) }
        let list = ProbeResult.collection(ProbeCollection(id: "L", title: "L", entryCount: 5, entries: entries))
        var five = try plan("https://www.youtube.com/@x/videos", probe: list, kind: .channel)
        let all = try #require(SizeEstimate.bytes(five.request, list))
        five.request.options.filters.selectedIDs = ["c1"]
        #expect(SizeEstimate.bytes(five.request, list) == all / 5)
        five.request.options.filters.selectedIDs = nil
        #expect(SizeEstimate.bytes(five.request, list, archived: ["c0", "c1", "c2"]) == all * 2 / 5)
        five.request.options.filters.titleExcludes = "live"
        #expect(SizeEstimate.bytes(five.request, list) == all * 4 / 5)
        #expect(SizeEstimate.bytes(try plan("https://www.youtube.com/@x/releases", kind: .artistReleases).request, list) == nil)

        var song = ProbeItem(id: "a", title: "A")
        song.duration = 186
        song.acodec = "mp4a.40.2"
        song.filesize = 4_100_000
        #expect(SizeEstimate.bytes(try plan("https://x.test/a").request, .item(song)) == 4_100_000)
        let alac = try #require(SizeEstimate.bytes(try plan("https://x.test/a", format: .lossless).request, .item(song)))
        #expect(alac > 25_000_000 && alac < 40_000_000)
    }

    @Test func tooLittleSpaceIsSummedUpOverTheBatch() throws {
        var song = ProbeItem(id: "a", title: "A")
        song.acodec = "mp4a.40.2"
        song.filesize = 60
        let plans = [try plan("https://x.test/a", probe: .item(song)), try plan("https://x.test/b", probe: .item(song))]
        #expect(Intake.shortage(for: plans, available: { _ in 100 }, archived: { _ in [] }) == Intake.Shortage(needed: 120, available: 100))
        #expect(Intake.shortage(for: Array(plans.prefix(1)), available: { _ in 100 }, archived: { _ in [] }) == nil)
        #expect(Intake.shortage(for: plans, available: { _ in nil }, archived: { _ in [] }) == nil)
    }
}
