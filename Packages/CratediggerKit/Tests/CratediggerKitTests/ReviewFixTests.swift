import Foundation
import Testing
@testable import CratediggerKit

// Regression tests for the findings of the M1 review (2026-11-22), kept in the suites they belong to.

extension ArgumentBuilderTests {
    func args(_ format: OutputFormat, _ kind: LinkKind, url: String, items: Int? = nil, site: Site = .youtube,
              options: DownloadOptions = DownloadOptions(), explicit: Int? = nil) throws -> [String] {
        let request = JobRequest(url: URL(string: url)!, kind: kind, site: site, format: format, options: options,
                                 destinationFolder: "/M", itemCount: items, explicitNumber: explicit,
                                 explicitDigits: explicit == nil ? nil : 4)
        return try ArgumentBuilder.arguments(for: request, context: Golden.context)
    }

    func value(after flag: String, in args: [String]) -> String? {
        args.firstIndex(of: flag).map { args[$0 + 1] }
    }

    @Test func singleVideoLinksNeverDownloadTheirPlaylist() throws {
        let mix = try args(.m4a, .single, url: "https://www.youtube.com/watch?v=BHcfpV8vUZU&list=RDBHcfpV8vUZU")
        #expect(mix.contains("--no-playlist"))
        #expect(mix.last == "https://www.youtube.com/watch?v=BHcfpV8vUZU&list=RDBHcfpV8vUZU")
        #expect(try !args(.m4a, .playlist, url: "https://www.youtube.com/playlist?list=PLx", items: 12).contains("--no-playlist"))
        #expect(try !args(.mp4, .channel, url: "https://www.youtube.com/@x/videos", items: 12).contains("--no-playlist"))
    }

    @Test func searchesAreBoundedYtsearchQueries() throws {
        let url = URLClassifier.search("grupo raro noche").url.absoluteString
        let search = try args(.m4a, .search, url: url)
        #expect(Array(search.suffix(2)) == ["--", "ytsearch20:grupo raro noche"])
        #expect(!search.contains("--no-playlist"))
        var picked = DownloadOptions()
        picked.filters.selectedIDs = ["BHcfpV8vUZU"]
        let three = try args(.m4a, .search, url: url, items: 3, options: picked)
        #expect(three.last == "ytsearch3:grupo raro noche")
        #expect(value(after: "--match-filters", in: three) == "id~='^(BHcfpV8vUZU)$'")
        #expect(try args(.m4a, .search, url: url, items: 5000).last == "ytsearch100:grupo raro noche")
        // A pasted results page is form-encoded ("+" = space).
        let pasted = "https://www.youtube.com/results?search_query=grupo+raro+%2B+friends"
        #expect(URLClassifier.classify(pasted)?.kind == .search)
        #expect(try args(.m4a, .search, url: pasted).last == "ytsearch20:grupo raro + friends")
        // A "search" without a query behaves like one video.
        let odd = try args(.m4a, .search, url: "https://www.youtube.com/watch?v=jHz9qwFClh4")
        #expect(odd.contains("--no-playlist") && odd.last == "https://www.youtube.com/watch?v=jHz9qwFClh4")
    }

    @Test func playlistAlbumIsThePlaylistTitle() throws {
        let playlist = try args(.m4a, .playlist, url: "https://www.youtube.com/playlist?list=PLx", items: 12)
        #expect(playlist.contains("%(playlist_title)s:%(album)s"))
        #expect(playlist.contains("%(playlist_uploader,uploader)s:%(album_artist)s"))
        #expect(!playlist.contains("%(album,playlist_title)s:%(album)s"))
        let album = try args(.m4a, .album, url: "https://music.youtube.com/playlist?list=OLAK5uy_x", items: 9, site: .youtubeMusic)
        #expect(album.contains("%(album,playlist_title)s:%(album)s"))
    }

    @Test func customTemplateKeepsTheSubscriptionNumber() throws {
        var options = DownloadOptions()
        options.customTemplate = "%(n_entries+1-playlist_index)03d - %(title)s"
        let replaced = try args(.m4a, .single, url: "https://www.youtube.com/watch?v=BHcfpV8vUZU", options: options, explicit: 215)
        #expect(value(after: "-o", in: replaced) == "0215 - %(title)s.%(ext)s")
        options.customTemplate = "%(uploader)s - %(title)s"
        let prefixed = try args(.m4a, .single, url: "https://www.youtube.com/watch?v=BHcfpV8vUZU", options: options, explicit: 215)
        #expect(value(after: "-o", in: prefixed) == "0215 - %(uploader)s - %(title)s.%(ext)s")
        #expect(prefixed.contains("215:%(track_number)s"))
    }

    @Test func probeSelectionMatchesTheDownload() {
        func request(_ format: OutputFormat, lossless: Bool = false) -> JobRequest {
            JobRequest(url: URL(string: "https://www.youtube.com/watch?v=BHcfpV8vUZU")!, kind: .single, site: .youtube,
                       format: format, destinationFolder: "/M", sourceIsLossless: lossless)
        }
        #expect(ArgumentBuilder.selectionArguments(for: request(.mp4), context: Golden.context)
            == ["--merge-output-format", "mp4", "-S", "vcodec:h264,lang,quality,res,fps,hdr:12,acodec:aac"])
        #expect(ArgumentBuilder.selectionArguments(for: request(.m4a), context: Golden.context) == ["-f", "ba[acodec^=mp4a]/ba[acodec^=mp3]/ba/b"])
        #expect(ArgumentBuilder.selectionArguments(for: request(.m4a, lossless: true), context: Golden.context) == ["-f", "ba/b"])
        #expect(ArgumentBuilder.effectiveFormat(for: request(.m4a, lossless: true)) == .lossless)
        #expect(ArgumentBuilder.effectiveFormat(for: request(.mp3, lossless: true)) == .mp3)
        var av1 = Golden.context
        av1.hardwareAV1 = true
        #expect(ArgumentBuilder.selectionArguments(for: request(.mp4), context: av1).last?.hasPrefix("vcodec:av01") == true)
    }
}

extension URLNormalizerTests {
    @Test func validTrailingUnderscoresAreKept() {
        #expect(normalized("https://www.youtube.com/playlist?list=PLrEnWoR732-BHrPp_Pm8_VleD68f9s14_")
            == "https://www.youtube.com/playlist?list=PLrEnWoR732-BHrPp_Pm8_VleD68f9s14_")
        #expect(normalized("https://www.youtube.com/@some_handle_") == "https://www.youtube.com/@some_handle_/videos")
        #expect(normalized("https://soundcloud.com/some_artist_") == "https://soundcloud.com/some_artist_/tracks")
        // Markdown emphasis around a link is still removed.
        #expect(normalized("_https://youtu.be/BHcfpV8vUZU_") == "https://www.youtube.com/watch?v=BHcfpV8vUZU")
        #expect(normalized("**https://youtu.be/BHcfpV8vUZU**,") == "https://www.youtube.com/watch?v=BHcfpV8vUZU")
    }

    @Test func musicArtistPagesAndSoundCloudArtists() {
        #expect(normalized("https://music.youtube.com/channel/UCabcdefghijklmnopqrstuv") == "https://www.youtube.com/channel/UCabcdefghijklmnopqrstuv/releases")
        #expect(normalized("https://music.youtube.com/browse/UCabcdefghijklmnopqrstuv") == "https://www.youtube.com/channel/UCabcdefghijklmnopqrstuv/releases")
        #expect(normalized("https://music.youtube.com/browse/MPREb_abc") == "https://music.youtube.com/browse/MPREb_abc")
        #expect(normalized("https://soundcloud.com/artist") == "https://soundcloud.com/artist/tracks")
        #expect(normalized("https://m.soundcloud.com/artist") == "https://m.soundcloud.com/artist/tracks")
        #expect(normalized("https://soundcloud.com/artist/sets/album") == "https://soundcloud.com/artist/sets/album")
        #expect(normalized("https://soundcloud.com/discover") == "https://soundcloud.com/discover")
        #expect(normalized("https://on.soundcloud.com/AbCd") == "https://on.soundcloud.com/AbCd")
    }

    @Test func channelTabsForTheTopicChannelHint() {
        func url(_ text: String, _ tab: String) -> String? { URLNormalizer.channelURL(URL(string: text)!, tab: tab)?.absoluteString }
        #expect(url("https://www.youtube.com/@SomeArtist-Topic/videos", "releases") == "https://www.youtube.com/@SomeArtist-Topic/releases")
        #expect(url("https://www.youtube.com/channel/UCabc/videos", "") == "https://www.youtube.com/channel/UCabc")
        #expect(url("https://www.youtube.com/watch?v=BHcfpV8vUZU", "releases") == nil)
        #expect(url("https://www.youtube.com/@handle", "") == nil, "already the bare channel")
    }
}

extension LinkExtractorTests {
    @Test func ordinaryWordsAreNotLinks() {
        #expect(LinkExtractor.links(in: "New playlist https://youtu.be/BHcfpV8vUZU - artwork in cover.jpg").map(\.absoluteString)
            == ["https://www.youtube.com/watch?v=BHcfpV8vUZU"])
        #expect(LinkExtractor.parse("St.Vincent") == .search("St.Vincent"))
        #expect(LinkExtractor.parse("Los Mirlos feat.Cumbia") == .search("Los Mirlos feat.Cumbia"))
        // Real links without a scheme still work.
        #expect(LinkExtractor.links(in: "try youtube.com/watch?v=BHcfpV8vUZU and www.example.com/page").map(\.absoluteString)
            == ["https://www.youtube.com/watch?v=BHcfpV8vUZU", "https://www.example.com/page"])
    }
}

extension QualityVerdictTests {
    @Test func musicFromMuxedVideoJudgesTheAudio() {
        // Review's real run: H.264 + AAC source through the MP3 recipe.
        #expect(ItemDone(ext: "mp3", acodec: "mp4a.40.2", vcodec: "avc1.64001F").quality(for: .mp3) == .converted(from: "AAC", to: "MP3"))
        #expect(ItemDone(ext: "m4a", acodec: "vorbis", vcodec: "vp8").quality(for: .m4a) == .converted(from: "Vorbis", to: "AAC"))
        #expect(ItemDone(ext: "m4a", acodec: "mp4a.40.2", vcodec: "avc1").quality(for: nil) == .noReencode(codec: "AAC", kbps: nil))
        // A lossless source switched to ALAC: judge with the effective format.
        let request = JobRequest(url: URL(string: "https://artist.bandcamp.com/track/song")!, kind: .single, site: .bandcamp,
                                 format: .m4a, destinationFolder: "/M", sourceIsLossless: true)
        #expect(ItemDone(ext: "m4a", acodec: "flac").quality(for: ArgumentBuilder.effectiveFormat(for: request)) == .lossless(codec: "ALAC"))
    }
}

extension ErrorInterpreterTests {
    @Test func skippedItemsDoNotHideTheRealFailure() throws {
        let lines = [
            "ERROR: [youtube] aaaaaaaaaaa: Private video. Sign in if you've been granted access to this video.",
            "ERROR: Postprocessing: Error opening output files: Invalid argument",
        ]
        let diagnosis = try #require(ErrorInterpreter.diagnose(lines: lines))
        #expect(diagnosis.kind == .other)
        #expect(!diagnosis.countsAsSkipped)
        #expect(diagnosis.message == "Postprocessing: Error opening output files: Invalid argument")
        // Only skips: the job reports a skip.
        #expect(ErrorInterpreter.diagnose(lines: [lines[0], "ERROR: [youtube] b: Premieres in 2 hours"])?.countsAsSkipped == true)
    }

    @Test func weakWarningsDoNotExplainUnknownErrors() throws {
        let subtitles = "WARNING: [youtube] BHcfpV8vUZU: Unable to download video subtitles for 'en': HTTP Error 429: Too Many Requests"
        let diagnosis = try #require(ErrorInterpreter.diagnose(lines: [subtitles, "ERROR: Postprocessing: Conversion failed!"]))
        #expect(diagnosis.kind == .other)
        #expect(diagnosis.pauseMinutes == nil)
        // …but they do explain a symptom.
        #expect(ErrorInterpreter.diagnose(lines: [subtitles, "ERROR: [youtube] BHcfpV8vUZU: Requested format is not available"])?.kind == .rateLimited)
    }

    @Test func topicChannelsWithoutVideosTab() throws {
        let diagnosis = try #require(ErrorInterpreter.diagnose(line: "ERROR: [youtube:tab] @SomeArtist-Topic: This channel does not have a videos tab"))
        #expect(diagnosis.kind == .missingChannelTab)
        #expect(diagnosis.action == .useReleasesTab)
        #expect(diagnosis.itemID == "@SomeArtist-Topic")
    }
}

extension TemplatePreviewTests {
    /// The preview runs on every keystroke: odd input must never crash or blow up.
    @Test func oddInputNeverCrashesOrExplodes() {
        let fields: [String: TemplateValue] = ["title": .string("1e300"), "n_entries": .int(214), "nan": .string("nan")]
        #expect(!render("%(n_entries+99999999999999999999)d", fields).isEmpty)
        #expect(render("%(title)d", fields).hasPrefix("1000000000"))
        #expect(render("%(title)99999999s", fields).count == TemplatePreview.maximumWidth)
        #expect(render("%(title).99999999999999999999s", fields) == "1e300")
        #expect(render("%(nan)d|%(n_entries+nan)d", fields) == "NA|NA")
        #expect(render("%(playlist_index)s", ["playlist_index": .int(3), "n_entries": .double(.infinity)]) == "3")
        #expect(render("%(timestamp>%Y)s", ["timestamp": .double(1e300)]) == "NA")
    }
}
