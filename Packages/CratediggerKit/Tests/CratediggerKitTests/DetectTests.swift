import Foundation
import Testing
@testable import CratediggerKit

struct URLCase: CustomTestStringConvertible, Sendable {
    let input: String
    let site: Site
    let kind: LinkKind
    var testDescription: String { input }
}

let urlTable: [URLCase] = [
    // YouTube singles and their variants
    URLCase(input: "https://www.youtube.com/watch?v=BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "https://youtu.be/BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "https://youtu.be/BHcfpV8vUZU?si=abc123", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube.com/shorts/BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube.com/live/BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube.com/embed/BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "https://m.youtube.com/watch?v=BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube-nocookie.com/embed/BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "https://music.youtube.com/watch?v=BHcfpV8vUZU", site: .youtubeMusic, kind: .single),
    URLCase(input: "youtube.com/watch?v=BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "www.youtube.com/watch?v=BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "HTTPS://WWW.YOUTUBE.COM/watch?v=BHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube.com/watch?v=BHcfpV8vUZU&t=42s", site: .youtube, kind: .single),
    URLCase(input: "https://youtu.be/BHcfpV8vUZU.", site: .youtube, kind: .single),
    URLCase(input: "(https://www.youtube.com/watch?v=BHcfpV8vUZU)", site: .youtube, kind: .single),
    URLCase(input: "<https://www.youtube.com/watch?v=BHcfpV8vUZU>", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube.com/watch?v=BHcfpV8vUZU&list=PLabc123def", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube.com/watch?v=BHcfpV8vUZU&list=OLAK5uy_abc", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube.com/watch?v=BHcfpV8vUZU&list=RDBHcfpV8vUZU", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube.com/watch?v=BHcfpV8vUZU&list=WL", site: .youtube, kind: .single),
    URLCase(input: "https://www.youtube.com/@handle/live", site: .youtube, kind: .single),
    // YouTube lists
    URLCase(input: "https://www.youtube.com/playlist?list=PLabc123def", site: .youtube, kind: .playlist),
    URLCase(input: "https://www.youtube.com/playlist?list=UUabcdef", site: .youtube, kind: .playlist),
    URLCase(input: "https://www.youtube.com/playlist?list=FLabcdef", site: .youtube, kind: .playlist),
    URLCase(input: "https://www.youtube.com/playlist?list=WL", site: .youtube, kind: .playlist),
    URLCase(input: "https://www.youtube.com/playlist?list=OLAK5uy_abc", site: .youtube, kind: .album),
    URLCase(input: "https://music.youtube.com/playlist?list=OLAK5uy_abc", site: .youtubeMusic, kind: .album),
    URLCase(input: "https://music.youtube.com/browse/MPREb_abc", site: .youtubeMusic, kind: .album),
    // YouTube channels
    URLCase(input: "https://www.youtube.com/@discodelicdiscosviajantes6959/videos", site: .youtube, kind: .channel),
    URLCase(input: "https://www.youtube.com/@discodelicdiscosviajantes6959", site: .youtube, kind: .channel),
    URLCase(input: "https://youtube.com/@handle/featured", site: .youtube, kind: .channel),
    URLCase(input: "https://www.youtube.com/channel/UCabcdefghijklmnopqrstuv", site: .youtube, kind: .channel),
    URLCase(input: "https://www.youtube.com/c/SomeName", site: .youtube, kind: .channel),
    URLCase(input: "https://www.youtube.com/user/SomeName", site: .youtube, kind: .channel),
    URLCase(input: "https://www.youtube.com/@handle/shorts", site: .youtube, kind: .channel),
    URLCase(input: "https://www.youtube.com/@handle/streams", site: .youtube, kind: .channel),
    URLCase(input: "https://www.youtube.com/@ÑandúMúsica", site: .youtube, kind: .channel),
    URLCase(input: "https://www.youtube.com/@handle/releases", site: .youtube, kind: .artistReleases),
    URLCase(input: "https://www.youtube.com/@handle/playlists", site: .youtube, kind: .artistReleases),
    // Normalised to www.youtube.com/channel/UC…/releases (yt-dlp would otherwise take the uploads).
    URLCase(input: "https://music.youtube.com/channel/UCabcdefghijklmnopqrstuv", site: .youtube, kind: .artistReleases),
    URLCase(input: "https://www.youtube.com/results?search_query=grupo+raro", site: .youtube, kind: .search),
    URLCase(input: "ytsearch20:grupo raro", site: .youtube, kind: .search),
    // SoundCloud
    URLCase(input: "https://soundcloud.com/artist/track-name", site: .soundcloud, kind: .single),
    URLCase(input: "https://m.soundcloud.com/artist/track-name", site: .soundcloud, kind: .single),
    URLCase(input: "https://soundcloud.com/artist/sets/album-name", site: .soundcloud, kind: .playlist),
    URLCase(input: "https://soundcloud.com/artist", site: .soundcloud, kind: .channel),
    URLCase(input: "https://soundcloud.com/artist/tracks", site: .soundcloud, kind: .channel),
    URLCase(input: "https://soundcloud.com/artist/likes", site: .soundcloud, kind: .playlist),
    URLCase(input: "https://on.soundcloud.com/AbCdEf", site: .soundcloud, kind: .unknown),
    // Bandcamp
    URLCase(input: "https://artist.bandcamp.com/track/song", site: .bandcamp, kind: .single),
    URLCase(input: "https://artist.bandcamp.com/album/record", site: .bandcamp, kind: .album),
    URLCase(input: "https://artist.bandcamp.com/", site: .bandcamp, kind: .artistReleases),
    URLCase(input: "https://artist.bandcamp.com/music", site: .bandcamp, kind: .artistReleases),
    // Other sites
    URLCase(input: "https://www.mixcloud.com/dj/mix-name/", site: .mixcloud, kind: .single),
    URLCase(input: "https://www.mixcloud.com/dj/", site: .mixcloud, kind: .channel),
    URLCase(input: "https://vimeo.com/123456789", site: .vimeo, kind: .single),
    URLCase(input: "https://player.vimeo.com/video/123456789", site: .vimeo, kind: .single),
    URLCase(input: "https://vimeo.com/channels/staffpicks", site: .vimeo, kind: .playlist),
    URLCase(input: "https://archive.org/details/some-item", site: .archiveOrg, kind: .unknown),
    URLCase(input: "https://www.twitch.tv/videos/123456", site: .twitch, kind: .single),
    URLCase(input: "https://clips.twitch.tv/SomeClip", site: .twitch, kind: .single),
    URLCase(input: "https://x.com/user/status/123456", site: .x, kind: .single),
    URLCase(input: "https://twitter.com/user/status/123456", site: .x, kind: .single),
    URLCase(input: "https://www.instagram.com/reel/AbC123/", site: .instagram, kind: .single),
    URLCase(input: "https://www.tiktok.com/@user/video/123456", site: .tiktok, kind: .single),
    URLCase(input: "https://www.tiktok.com/@user", site: .tiktok, kind: .channel),
    URLCase(input: "https://www.reddit.com/r/music/comments/abc123/title/", site: .reddit, kind: .single),
    URLCase(input: "https://www.dailymotion.com/video/x8abc", site: .dailymotion, kind: .single),
    URLCase(input: "https://dai.ly/x8abc", site: .dailymotion, kind: .single),
    URLCase(input: "https://www.bilibili.com/video/BV1xx411c7mD", site: .bilibili, kind: .single),
    URLCase(input: "https://example.com/some/page", site: .other, kind: .unknown),
]

@Suite("URLClassifier")
struct URLClassifierTests {
    @Test func tableHasAtLeastSixtyURLs() {
        #expect(urlTable.count >= 60)
    }

    @Test(arguments: urlTable)
    func classifies(_ entry: URLCase) throws {
        let result = try #require(URLClassifier.classify(entry.input))
        #expect(result.site == entry.site)
        #expect(result.kind == entry.kind)
    }

    @Test func videoInsidePlaylistOffersWholePlaylist() throws {
        let result = try #require(URLClassifier.classify("https://www.youtube.com/watch?v=BHcfpV8vUZU&list=PLabc123def"))
        #expect(result.videoID == "BHcfpV8vUZU")
        #expect(result.listKind == .playlist)
        #expect(result.playlistURL?.absoluteString == "https://www.youtube.com/playlist?list=PLabc123def")
    }

    @Test func mixHasNoWholePlaylistChoice() throws {
        let result = try #require(URLClassifier.classify("https://www.youtube.com/watch?v=BHcfpV8vUZU&list=RDBHcfpV8vUZU"))
        #expect(result.listKind == .mix)
        #expect(result.playlistURL == nil)
    }

    @Test func privateListsNeedCookiesOnlyAsWholeList() throws {
        let video = try #require(URLClassifier.classify("https://www.youtube.com/watch?v=BHcfpV8vUZU&list=WL"))
        #expect(!video.requiresCookies)
        let list = try #require(URLClassifier.classify("https://www.youtube.com/playlist?list=LL"))
        #expect(list.requiresCookies)
    }

    @Test func channelTabIsRecorded() throws {
        let result = try #require(URLClassifier.classify("https://www.youtube.com/@handle/shorts"))
        #expect(result.channelTab == .shorts)
        #expect(result.kindLabel == "YouTube channel")
    }

    @Test func searchKeepsQuery() throws {
        let result = try #require(URLClassifier.classify("ytsearch20:grupo raro"))
        #expect(result.searchQuery == "grupo raro")
        #expect(result.url.absoluteString.hasPrefix("https://www.youtube.com/results?search_query="))
    }

    @Test func nonLinksAreRejected() {
        #expect(URLClassifier.classify("hello world") == nil)
        #expect(URLClassifier.classify("ftp://example.com/file.mp3") == nil)
        #expect(URLClassifier.classify("javascript:alert(1)") == nil)
        #expect(URLClassifier.classify("file:///etc/passwd") == nil)
        #expect(URLClassifier.classify("-o /tmp/evil") == nil)
    }
}

@Suite("URLNormalizer")
struct URLNormalizerTests {
    func normalized(_ text: String) -> String? { URLNormalizer.normalize(text)?.absoluteString }

    @Test func youTubeShortLinkBecomesWatchURLWithoutTracking() {
        #expect(normalized("https://youtu.be/BHcfpV8vUZU?si=x&t=42") == "https://www.youtube.com/watch?v=BHcfpV8vUZU")
    }

    @Test func keepsVideoAndListOnly() {
        #expect(normalized("https://www.youtube.com/watch?v=BHcfpV8vUZU&list=PLx&index=3&pp=abc&feature=share")
            == "https://www.youtube.com/watch?v=BHcfpV8vUZU&list=PLx")
    }

    @Test func shortsLiveEmbedBecomeWatch() {
        for path in ["shorts", "live", "embed"] {
            #expect(normalized("https://youtube.com/\(path)/BHcfpV8vUZU") == "https://www.youtube.com/watch?v=BHcfpV8vUZU")
        }
    }

    @Test func channelWithoutTabGetsVideos() {
        #expect(normalized("youtube.com/@handle") == "https://www.youtube.com/@handle/videos")
        #expect(normalized("https://www.youtube.com/channel/UC123/featured") == "https://www.youtube.com/channel/UC123/videos")
        #expect(normalized("https://www.youtube.com/@handle/releases") == "https://www.youtube.com/@handle/releases")
    }

    @Test func addsSchemeAndUpgradesKnownHosts() {
        #expect(normalized("soundcloud.com/artist/track") == "https://soundcloud.com/artist/track")
        #expect(normalized("http://soundcloud.com/artist/track") == "https://soundcloud.com/artist/track")
    }

    @Test func idCaseIsKeptWhileHostIsLowercased() {
        #expect(normalized("HTTPS://WWW.YOUTUBE.COM/watch?v=BHcfpV8vUZU") == "https://www.youtube.com/watch?v=BHcfpV8vUZU")
    }

    @Test func unknownHostsOnlyLoseUniversalTracking() {
        #expect(normalized("https://example.com/a?id=5&utm_source=x&t=9") == "https://example.com/a?id=5&t=9")
    }

    @Test func balancedParenthesesStayUnbalancedAreStripped() {
        #expect(normalized("https://en.wikipedia.org/wiki/Foo_(bar)") == "https://en.wikipedia.org/wiki/Foo_(bar)")
        #expect(normalized("https://example.com/x)") == "https://example.com/x")
    }

    @Test func trailingProsePunctuationIsStripped() {
        #expect(normalized("https://youtu.be/BHcfpV8vUZU,") == "https://www.youtube.com/watch?v=BHcfpV8vUZU")
        #expect(normalized("\"https://youtu.be/BHcfpV8vUZU\"!") == "https://www.youtube.com/watch?v=BHcfpV8vUZU")
    }

    @Test func rejectsNonHTTPAndWords() {
        #expect(normalized("hello") == nil)
        #expect(normalized("mailto:someone@example.com") == nil)
        #expect(normalized("https://") == nil)
        #expect(normalized("https://localhost/x") == nil)
    }
}

@Suite("LinkExtractor")
struct LinkExtractorTests {
    @Test func findsLinksInProseInOrderWithoutDuplicates() {
        let text = "Two picks: https://youtu.be/BHcfpV8vUZU, and (soundcloud.com/artist/track). Again https://www.youtube.com/watch?v=BHcfpV8vUZU&si=1"
        let links = LinkExtractor.links(in: text).map(\.absoluteString)
        #expect(links == ["https://www.youtube.com/watch?v=BHcfpV8vUZU", "https://soundcloud.com/artist/track"])
    }

    @Test func oneLinkPerLineMakesABatch() {
        let text = "https://youtu.be/BHcfpV8vUZU\nhttps://youtu.be/jHz9qwFClh4\n\nhttps://artist.bandcamp.com/album/record\n"
        #expect(LinkExtractor.parse(text) == .links([
            URL(string: "https://www.youtube.com/watch?v=BHcfpV8vUZU")!,
            URL(string: "https://www.youtube.com/watch?v=jHz9qwFClh4")!,
            URL(string: "https://artist.bandcamp.com/album/record")!,
        ]))
    }

    @Test func plainTextBecomesSearch() {
        #expect(LinkExtractor.parse("grupo raro noche de luna") == .search("grupo raro noche de luna"))
        #expect(LinkExtractor.parse("ytsearch5:discos viajantes") == .search("discos viajantes"))
    }

    @Test func emptyAndBrokenInputs() {
        #expect(LinkExtractor.parse("   \n ") == .empty)
        #expect(LinkExtractor.parse("ftp://example.com/x") == .empty)
    }

    @Test func readsWeblocAndURLFiles() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cd-links-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }

        let webloc = folder.appending(path: "a.webloc")
        let plist = try PropertyListSerialization.data(fromPropertyList: ["URL": "https://youtu.be/BHcfpV8vUZU"], format: .xml, options: 0)
        try plist.write(to: webloc)
        #expect(LinkExtractor.links(fromFileAt: webloc).map(\.absoluteString) == ["https://www.youtube.com/watch?v=BHcfpV8vUZU"])

        let shortcut = folder.appending(path: "b.url")
        try Data("[InternetShortcut]\r\nURL=https://soundcloud.com/artist/track\r\n".utf8).write(to: shortcut)
        #expect(LinkExtractor.links(fromFileAt: shortcut).map(\.absoluteString) == ["https://soundcloud.com/artist/track"])
    }
}

@Suite("ModeRules")
struct ModeRulesTests {
    func classify(_ text: String) -> Classification { URLClassifier.classify(text)! }

    @Test func musicHostsAreMusic() {
        #expect(ModeRules.mode(for: classify("https://music.youtube.com/watch?v=BHcfpV8vUZU")) == .music)
        #expect(ModeRules.mode(for: classify("https://soundcloud.com/a/b")) == .music)
        #expect(ModeRules.mode(for: classify("https://artist.bandcamp.com/album/x")) == .music)
        #expect(ModeRules.mode(for: classify("https://www.youtube.com/@handle/releases")) == .music)
    }

    @Test func probeCategoriesAndTopicChannels() {
        let video = classify("https://www.youtube.com/watch?v=BHcfpV8vUZU")
        #expect(ModeRules.mode(for: video, categories: ["Music"]) == .music)
        #expect(ModeRules.mode(for: video, channel: "Grupo Raro - Topic") == .music)
        #expect(ModeRules.mode(for: video, categories: ["Education"]) == .video)
    }

    @Test func fallsBackToLastModeForHost() {
        let video = classify("https://vimeo.com/123456789")
        #expect(ModeRules.mode(for: video, lastModeForHost: .music) == .music)
        #expect(ModeRules.hostKey(for: URL(string: "https://m.youtube.com/x")!) == "youtube.com")
    }
}
