import Foundation
import Testing
@testable import CratediggerKit

/// Fixtures are trimmed real `yt-dlp -J` and `ffprobe` outputs (2026-11-22).
@Suite("ProbeParser")
struct ProbeParserTests {
    func fixture(_ name: String) throws -> Data {
        try Data(contentsOf: Fixtures.folder.appending(path: name))
    }

    @Test func singleItemWithTheSelectedFormat() throws {
        guard case let .item(item) = try ProbeParser.parse(try fixture("Probe/single-m4a.json")) else {
            Issue.record("expected an item"); return
        }
        #expect(item.id == "BHcfpV8vUZU")
        #expect(item.title == "Orchestra Mc Karl / Target")
        #expect(item.channel == "Vinyle Archéologie")
        #expect(item.duration == 186)
        #expect(item.formatID == "140" && item.ext == "m4a" && item.acodec == "mp4a.40.2")
        #expect(item.abr.map { Int($0.rounded()) } == 130)
        #expect(item.filesize == 3_014_908)
        #expect(item.categories == ["Music"])
        #expect(!item.isLossless)
        #expect(QualityVerdict.predict(for: item, format: .m4a).badge == "No re-encode · AAC 130 kbps")
        #expect(QualityVerdict.predict(for: item, format: .mp3) == .converted(from: "AAC", to: "MP3"))
        #expect(item.templateFields["uploader"] == .string("Vinyle Archéologie"))
    }

    @Test func mergedVideoReadsBothParts() throws {
        guard case let .item(item) = try ProbeParser.parse(try fixture("Probe/video-mp4.json")) else {
            Issue.record("expected an item"); return
        }
        #expect(item.formatID == "136+140")
        #expect(item.vcodec?.hasPrefix("avc1") == true)
        #expect(item.acodec == "mp4a.40.2")
        #expect(item.filesize == 7_863_080) // 4,617,372 (video) + 3,245,708 (audio)
        #expect(item.height == 720)
        #expect(QualityVerdict.predict(for: item, format: .mp4).badge == "No re-encode · H.264")
    }

    @Test func flatChannelWithCountAndSquareAvatar() throws {
        guard case let .collection(channel) = try ProbeParser.parse(try fixture("Probe/channel-flat.json")) else {
            Issue.record("expected a collection"); return
        }
        #expect(channel.title == "Vinyle Archéologie - Videos")
        #expect(channel.channel == "Vinyle Archéologie")
        #expect(channel.entryCount == 5686) // playlist_count, not the 3 entries kept in the fixture
        #expect(channel.entries.map(\.id) == ["Ooz7CKMg5E0", "Q88jlfh6y7w", "vmZ4t9hwSdU"])
        #expect(channel.entries.first?.duration == 207)
        #expect(channel.thumbnailURL != nil)
        #expect(!channel.hasNestedPlaylists)
    }

    @Test func badOutputThrows() {
        #expect(throws: ProbeError.unreadableOutput) { try ProbeParser.parse(Data("WARNING: nope".utf8)) }
    }
}

@Suite("ProbeService")
struct ProbeServiceTests {
    @Test func argumentsFollowTheLinkKind() {
        let tools = ToolPaths.inFolder("/T")
        let single = ProbeService.arguments(for: URL(string: "https://www.youtube.com/watch?v=BHcfpV8vUZU")!, kind: .single,
                                            selection: ["-f", "ba/b"], tools: tools)
        #expect(single.contains("--no-playlist") && single.contains("ba/b"))
        #expect(single.suffix(2) == ["--", "https://www.youtube.com/watch?v=BHcfpV8vUZU"])
        let channel = ProbeService.arguments(for: URL(string: "https://www.youtube.com/@x/videos")!, kind: .channel, selection: ["-f", "ba/b"], tools: tools)
        #expect(channel.contains("--flat-playlist") && !channel.contains("ba/b"))
        let search = ProbeService.arguments(for: URLClassifier.search("grupo raro").url, kind: .search, selection: [], tools: tools)
        #expect(search.last == "ytsearch20:grupo raro")
        let check = SubscriptionCheck.arguments(for: URL(string: "https://www.youtube.com/@x/videos")!, archive: "/M/x/.cratedigger-archive.txt", tools: tools)
        #expect(check.contains("--break-on-existing") && check.contains("--lazy-playlist") && check.contains("/M/x/.cratedigger-archive.txt"))
        #expect(check.suffix(2) == ["--", "https://www.youtube.com/@x/videos"])
    }

    /// A stand-in yt-dlp prints the fixture and counts how often it ran.
    @Test func probesAreCachedForTenMinutes() async throws {
        let json = try String(contentsOf: Fixtures.folder.appending(path: "Probe/single-m4a.json"), encoding: .utf8)
        let fake = try FakeYtDlp("""
        echo run >> "$dir/runs"
        cat <<'JSON'
        \(json)
        JSON
        """)
        let clock = TestClock()
        let service = ProbeService(tools: fake.tools, now: clock.now)
        let url = URL(string: "https://www.youtube.com/watch?v=BHcfpV8vUZU")!
        let first = try await service.probe(url, kind: .single)
        let second = try await service.probe(url, kind: .single)
        #expect(first == second && first.title == "Orchestra Mc Karl / Target")
        clock.advance(by: 601)
        _ = try await service.probe(url, kind: .single)
        let runs = try String(contentsOf: fake.folder.appending(path: "runs"), encoding: .utf8).split(separator: "\n").count
        #expect(runs == 2)
    }

    @Test func failuresComeBackAsFriendlyDiagnoses() async throws {
        let fake = try FakeYtDlp("""
        echo 'ERROR: Unsupported URL: https://example.com/nothing' >&2
        exit 1
        """)
        let service = ProbeService(tools: fake.tools)
        await #expect(throws: ProbeError.self) { try await service.probe(URL(string: "https://example.com/nothing")!, kind: .unknown) }
        do {
            _ = try await service.probe(URL(string: "https://example.com/nothing")!, kind: .unknown)
        } catch let ProbeError.failed(diagnosis?) {
            #expect(diagnosis.kind == .unsupportedURL)
        }
    }
}

@Suite("JobPlanner")
struct JobPlannerTests {
    @Test func channelGoesIntoAFolderNamedAfterIt() throws {
        let paths = AppPaths.rooted(at: URL(filePath: "/H", directoryHint: .isDirectory))
        let data = try Data(contentsOf: Fixtures.folder.appending(path: "Probe/channel-flat.json"))
        let probe = try ProbeParser.parse(data)
        let classification = try #require(URLClassifier.classify("https://www.youtube.com/channel/UCKydEBEvAU5zkN8o1snt62A/videos"))
        let request = JobPlanner.request(for: classification, probe: probe, format: .m4a, paths: paths)
        #expect(request.kind == .channel)
        #expect(request.itemCount == 5686)
        #expect(request.destinationFolder == "/H/Music/Vinyle Archéologie")
        #expect(request.archiveFile == "/H/Music/Vinyle Archéologie/.cratedigger-archive.txt")
    }

    @Test func probeRefinesUnknownLinksAndLosslessSources() throws {
        let paths = AppPaths.rooted(at: URL(filePath: "/H", directoryHint: .isDirectory))
        let archive = try #require(URLClassifier.classify("https://archive.org/details/some-album"))
        #expect(archive.kind == .unknown)
        var album = ProbeCollection(id: "some-album", title: "Some Album", entryCount: 9)
        album.entries = [ProbeEntry(id: "01.flac")]
        let planned = JobPlanner.request(for: archive, probe: .collection(album), format: .m4a, paths: paths)
        #expect(planned.kind == .playlist && planned.destinationFolder == "/H/Music/Some Album")
        var flac = ProbeItem(id: "x", title: "Track")
        flac.acodec = "flac"
        let single = JobPlanner.request(for: archive, probe: .item(flac), format: .m4a, paths: paths)
        #expect(single.kind == .single && single.sourceIsLossless)
        #expect(ArgumentBuilder.effectiveFormat(for: single) == .lossless)
        let video = JobPlanner.request(for: archive, probe: .item(flac), format: .mp4, paths: paths)
        #expect(video.destinationFolder == "/H/Movies")
    }
}

@Suite("MediaInfo")
struct MediaInfoTests {
    @Test func readsCoverCodecsAndTagsFromM4AAndOpus() throws {
        let m4a = try #require(MediaInfo.parse(try Data(contentsOf: Fixtures.folder.appending(path: "Media/sample.m4a.json"))))
        #expect(m4a.audioCodec == "aac")
        #expect(m4a.cover?.width == 360 && m4a.cover?.height == 360)
        #expect(m4a.tags["comment"] == "https://www.youtube.com/watch?v=BHcfpV8vUZU")
        #expect(m4a.tags["artist"] == "Vinyle Archéologie")
        let opus = try #require(MediaInfo.parse(try Data(contentsOf: Fixtures.folder.appending(path: "Media/sample.opus.json"))))
        #expect(opus.audioCodec == "opus")
        #expect(opus.cover != nil)
        // Opus keeps its tags on the stream; the comment is the source URL (SPEC §10).
        #expect(opus.tags["comment"] == "https://www.youtube.com/watch?v=BHcfpV8vUZU")
        #expect(opus.videoCodec == nil)
        #expect(MediaInfo.parse(Data("{}".utf8))?.streams.isEmpty == true)
    }
}
