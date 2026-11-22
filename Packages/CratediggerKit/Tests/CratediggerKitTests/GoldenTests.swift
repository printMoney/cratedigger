import Foundation
import Testing
@testable import CratediggerKit

/// Exact argument arrays for every preset × link kind, stored in
/// `Fixtures/Golden/<preset>.json`. Any change to a recipe shows up as a diff there.
///
/// Record mode (after an intended change, then review the diff):
///     CRATEDIGGER_RECORD=1 scripts/test.sh --filter Golden
@Suite("Golden arguments")
struct GoldenArgumentTests {
    struct Case {
        var url: String
        var site: Site
        var items: Int?
        var folder: String?
    }

    /// A realistic link for each kind.
    static let cases: [LinkKind: Case] = [
        .single: Case(url: "https://www.youtube.com/watch?v=BHcfpV8vUZU", site: .youtube, items: nil, folder: nil),
        .playlist: Case(url: "https://www.youtube.com/playlist?list=PLrEnWoR732-BHrPp_Pm8_VleD68f9s14-", site: .youtube, items: 12, folder: "Joyas Tropicales"),
        .album: Case(url: "https://music.youtube.com/playlist?list=OLAK5uy_nMr9h2VlS-2PULNP7Ze8ULYFBXR7BL1V0", site: .youtubeMusic, items: 9, folder: "Sonido Amazónico"),
        .channel: Case(url: "https://www.youtube.com/@discodelicdiscosviajantes6959/videos", site: .youtube, items: 214, folder: "Discos Viajantes"),
        .artistReleases: Case(url: "https://www.youtube.com/@discodelicdiscosviajantes6959/releases", site: .youtube, items: 5, folder: "Discos Viajantes"),
        .search: Case(url: "https://www.youtube.com/results?search_query=grupo+raro+noche+de+luna", site: .youtube, items: nil, folder: nil),
        .unknown: Case(url: "https://example.com/media/session-42.html", site: .other, items: nil, folder: nil),
    ]

    static func request(_ format: OutputFormat, _ kind: LinkKind) -> JobRequest {
        let entry = cases[kind]!
        let base = format.mode == .music ? "/HOME/Music/Cratedigger" : "/HOME/Movies/Cratedigger"
        let folder = entry.folder.map { "\(base)/\($0)" } ?? base
        return JobRequest(url: URL(string: entry.url)!, kind: kind, site: entry.site, format: format,
                          destinationFolder: folder, itemCount: entry.items)
    }

    static var isRecording: Bool { ProcessInfo.processInfo.environment["CRATEDIGGER_RECORD"] == "1" }

    static func goldenFile(_ format: OutputFormat) -> URL {
        Fixtures.folder.appending(path: "Golden/\(format.rawValue).json")
    }

    @Test(arguments: OutputFormat.allCases)
    func everyKindMatchesItsGoldenFile(format: OutputFormat) throws {
        var actual: [String: [String]] = [:]
        for kind in LinkKind.allCases {
            actual[kind.rawValue] = try ArgumentBuilder.arguments(for: Self.request(format, kind), context: Golden.context)
        }
        let url = Self.goldenFile(format)
        if Self.isRecording {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try encoder.encode(actual).write(to: url)
            Issue.record("Recorded \(url.lastPathComponent); review the diff and run again without CRATEDIGGER_RECORD.")
            return
        }
        let expected = try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: url))
        #expect(Set(expected.keys) == Set(LinkKind.allCases.map(\.rawValue)))
        for kind in LinkKind.allCases {
            #expect(actual[kind.rawValue] == expected[kind.rawValue], "\(format.rawValue) × \(kind.rawValue) differs from its golden file")
        }
    }

    /// Spot checks on the recorded files, so a careless re-record can't hide a regression.
    @Test func goldenFilesKeepTheKeyDecisions() throws {
        func golden(_ format: OutputFormat) throws -> [String: [String]] {
            try JSONDecoder().decode([String: [String]].self, from: Data(contentsOf: Self.goldenFile(format)))
        }
        func value(after flag: String, in args: [String]) -> String? {
            args.firstIndex(of: flag).map { args[$0 + 1] }
        }
        let m4a = try golden(.m4a)
        #expect(value(after: "-o", in: m4a["single"]!) == "%(artist,uploader&{} - |)s%(title).150B.%(ext)s")
        #expect(value(after: "-o", in: m4a["playlist"]!) == "%(playlist_index)02d - %(artist&{} - |)s%(title).150B.%(ext)s")
        #expect(value(after: "-o", in: m4a["channel"]!) == "%(n_entries+1-playlist_index)03d - %(artist&{} - |)s%(title).150B.%(ext)s")
        #expect(value(after: "-o", in: m4a["artistReleases"]!)?.hasPrefix("%(playlist_title)s/") == true)
        #expect(m4a["album"]!.contains("%(album,playlist_title)s:%(album)s"))
        #expect(m4a["playlist"]!.contains("%(playlist_title)s:%(album)s"))
        #expect(m4a["single"]!.contains("--no-playlist") && !m4a["playlist"]!.contains("--no-playlist"))
        #expect(m4a["search"]!.last == "ytsearch20:grupo raro noche de luna")
        #expect(!m4a["single"]!.contains("--download-archive"))
        #expect(value(after: "--download-archive", in: m4a["channel"]!) == "/HOME/Music/Cratedigger/Discos Viajantes/.cratedigger-archive.txt")
        // Channel jobs of more than 50 items get Balanced pace.
        #expect(value(after: "--sleep-interval", in: m4a["channel"]!) == "3")
        #expect(!m4a["album"]!.contains("--sleep-interval"))

        let lossless = try golden(.lossless)
        #expect(lossless.values.allSatisfy { $0.contains("ExtractAudio+ffmpeg_o:-c:a alac") })
        let mp4 = try golden(.mp4)
        #expect(mp4.values.allSatisfy { value(after: "-S", in: $0) == "vcodec:h264,lang,quality,res,fps,hdr:12,acodec:aac" })
        #expect(mp4.values.allSatisfy { !$0.contains("--exec") && !$0.contains("-x") })
        let mkv = try golden(.originalVideo)
        #expect(mkv.values.allSatisfy { value(after: "--merge-output-format", in: $0) == "mkv" })
        for format in OutputFormat.allCases {
            for (kind, args) in try golden(format) {
                #expect(args.suffix(2).first == "--", "\(format) × \(kind) must end with -- URL")
                #expect(args.last.map { $0.hasPrefix("https://") || $0.hasPrefix("ytsearch") } == true)
            }
        }
    }

    @Test func relaxedFormatRetry() throws {
        let args = try ArgumentBuilder.arguments(for: Self.request(.m4a, .single), context: Golden.context)
        let relaxed = try #require(ArgumentBuilder.relaxingFormat(args))
        #expect(relaxed.firstIndex(of: "-f").map { relaxed[$0 + 1] } == "ba[acodec^=mp4a]/ba[acodec^=mp3]/ba/b/ba*/b*")
        #expect(relaxed.count == args.count)
        // Relaxing twice does nothing more; MP4 has no -f to relax.
        #expect(ArgumentBuilder.relaxingFormat(relaxed) == nil)
        #expect(ArgumentBuilder.relaxingFormat(try ArgumentBuilder.arguments(for: Self.request(.mp4, .single), context: Golden.context)) == nil)
        #expect(ArgumentBuilder.relaxingFormat(["-f", "ba[acodec^=opus]", "--", "https://x.test/"]) == ["-f", "ba[acodec^=opus]/b", "--", "https://x.test/"])
        // A "-f" that is really the URL after "--" is never touched.
        #expect(ArgumentBuilder.relaxingFormat(["--", "-f"]) == nil)
    }
}
