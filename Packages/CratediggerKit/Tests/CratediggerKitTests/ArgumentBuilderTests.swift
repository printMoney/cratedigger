import Foundation
import Testing
@testable import CratediggerKit

/// Inputs shared by the golden tests.
enum Golden {
    static let tools = ToolPaths.inFolder("/TOOLS")
    static let context = BuildContext(
        tools: tools,
        coverHookExecutable: "/Applications/Cratedigger.app/Contents/MacOS/Cratedigger",
        tempFolder: "/HOME/Library/Caches/io.github.USER.cratedigger/partial/JOB_ID"
    )
    static let channelURL = URL(string: "https://www.youtube.com/@discodelicdiscosviajantes6959/videos")!
    static let channelFolder = "/HOME/Music/Cratedigger/Discos Viajantes"

    static func request(_ format: OutputFormat, _ kind: LinkKind, url: URL = channelURL, items: Int? = 214) -> JobRequest {
        JobRequest(url: url, kind: kind, site: .youtube, format: format, destinationFolder: channelFolder, itemCount: items)
    }
}

@Suite("ArgumentBuilder")
struct ArgumentBuilderTests {
    /// SPEC Appendix B, argument for argument.
    @Test func appendixBChannelArchiveM4A() throws {
        let args = try ArgumentBuilder.arguments(for: Golden.request(.m4a, .channel), context: Golden.context)
        // Appendix B plus "--ignore-config" (M3 review: a user's own yt-dlp config must not apply)
        // and the end-of-list line (M5 review: a list that stopped half-way looked finished).
        let expected: [String] = [
            "--ignore-config",
            "--newline", "--progress", "--progress-delta", "0.5", "--color", "never",
            "--progress-template", "download:YTDLP_PROGRESS %(progress.{status,downloaded_bytes,total_bytes,total_bytes_estimate,speed,eta,fragment_index,fragment_count})j",
            "--progress-template", "postprocess:YTDLP_PP %(progress.{status,postprocessor})j",
            "--print", "before_dl:YTDLP_ITEM %(.{id,title,playlist_index,n_entries,webpage_url,duration,channel})j",
            "--print", "after_move:YTDLP_DONE %(.{id,title,filepath,ext,acodec,vcodec,format_id,abr})j",
            "--print", "playlist:YTDLP_LIST %(.{id,webpage_url})j",
            "--ffmpeg-location", "/TOOLS/ffmpeg", "--js-runtimes", "deno:/TOOLS/deno",
            "-P", "temp:/HOME/Library/Caches/io.github.USER.cratedigger/partial/JOB_ID",
            "-P", "/HOME/Music/Cratedigger/Discos Viajantes",
            "-o", "%(n_entries+1-playlist_index)03d - %(artist&{} - |)s%(title).150B.%(ext)s",
            "--download-archive", "/HOME/Music/Cratedigger/Discos Viajantes/.cratedigger-archive.txt",
            "-f", "ba[acodec^=mp4a]/ba[acodec^=mp3]/ba/b", "-x", "--audio-format", "mp3>mp3/m4a", "--audio-quality", "256K",
            "--embed-thumbnail", "--convert-thumbnails", "jpg",
            "--exec", "before_dl:'/Applications/Cratedigger.app/Contents/MacOS/Cratedigger' --cover --mode auto %(thumbnails.:.filepath)#q",
            "--embed-metadata",
            "--replace-in-metadata", "title", #"(?i)\s*[\(\[](?:official\s+(?:music\s+)?video|official\s+audio|audio|hq|hd|lyrics?|visuali[sz]er)[\)\]]"#, "",
            "--parse-metadata", #"title:(?P<artist>.+?)\s+[-–—]\s+(?P<title>.+)"#,
            "--parse-metadata", ":(?P<meta_date>)",
            "--parse-metadata", #"title:[\(\[](?P<meta_date>(?:19|20)\d{2})[\)\]]"#,
            "--parse-metadata", #"%(release_year)s:(?P<meta_date>\d{4})"#,
            "--parse-metadata", "%(n_entries+1-playlist_index)d:%(track_number)s",
            "--parse-metadata", "%(channel)s:%(album)s",
            "--parse-metadata", "%(channel)s:%(album_artist)s",
            "--sleep-requests", "1", "--sleep-interval", "3", "--max-sleep-interval", "8",
            "--", "https://www.youtube.com/@discodelicdiscosviajantes6959/videos",
        ]
        #expect(args == expected)
    }

    static let combinations: [(OutputFormat, LinkKind)] = OutputFormat.allCases.flatMap { format in
        LinkKind.allCases.map { (format, $0) }
    }

    /// Every preset × kind keeps the invariants that make the engine safe and parseable.
    @Test(arguments: combinations)
    func invariantsForEveryPresetAndKind(format: OutputFormat, kind: LinkKind) throws {
        let request = Golden.request(format, kind)
        let args = try ArgumentBuilder.arguments(for: request, context: Golden.context)
        #expect(Array(args.prefix(ArgumentBuilder.protocolArguments.count)) == ArgumentBuilder.protocolArguments)
        #expect(Array(args.suffix(2)) == ["--", request.url.absoluteString])
        #expect(args.filter { $0 == "--" }.count == 1)
        #expect(args.contains("temp:\(Golden.context.tempFolder)"))
        #expect(args.contains("--download-archive") == kind.isCollection)
        let usesALACFix = args.contains("ExtractAudio+ffmpeg_o:-c:a alac")
        #expect(usesALACFix == (format == .lossless))
        if format.mode == .music {
            #expect(args.contains("-x"))
            #expect(args.contains("--embed-metadata"))
            #expect(!args.contains("-N"))
            let selector = try #require(args.firstIndex(of: "-f").map { args[$0 + 1] })
            #expect(selector == format.formatSelector())
        } else {
            #expect(!args.contains("-x"))
            #expect(Array(args.drop { $0 != "-N" }.prefix(2)) == ["-N", "4"])
            #expect(!args.contains { $0.contains("--cover") })
        }
        let output = try #require(args.firstIndex(of: "-o").map { args[$0 + 1] })
        #expect(output.hasSuffix(".%(ext)s"))
        #expect(kind == .artistReleases || !output.contains("/"))
    }

    @Test func av1AndResolutionCapForMacMP4() throws {
        var context = Golden.context
        context.hardwareAV1 = true
        var request = Golden.request(.mp4, .single, items: nil)
        request.options.resolutionCap = .p1080
        let args = try ArgumentBuilder.arguments(for: request, context: context)
        #expect(args.contains("res:1080,vcodec:av01,lang,quality,res,fps,hdr:12,acodec:aac"))
        // Smoke run: without the filter a video with no AV1 came out as VP9, which QuickTime can't play.
        #expect(args.contains("bv*[vcodec!^=vp]+ba/b[vcodec!^=vp]/bv*+ba/b"))
        #expect(try ArgumentBuilder.arguments(for: Golden.request(.mp4, .single), context: Golden.context)
            .contains("vcodec:h264,lang,quality,res,fps,hdr:12,acodec:aac"))
    }

    @Test func mp3QualityAndFlacVariant() throws {
        var request = Golden.request(.mp3, .single)
        #expect(try ArgumentBuilder.arguments(for: request, context: Golden.context).contains { $0 == "0" })
        request.options.mp3Quality = .cbr320
        #expect(try ArgumentBuilder.arguments(for: request, context: Golden.context).contains("320K"))
        var flac = Golden.request(.lossless, .album)
        flac.options.losslessCodec = .flac
        let args = try ArgumentBuilder.arguments(for: flac, context: Golden.context)
        #expect(args.contains("flac"))
        #expect(!args.contains("ExtractAudio+ffmpeg_o:-c:a alac"))
    }

    @Test func losslessSourceSwitchesM4AToALAC() throws {
        var request = Golden.request(.m4a, .single)
        request.sourceIsLossless = true
        let args = try ArgumentBuilder.arguments(for: request, context: Golden.context)
        #expect(args.contains("alac"))
        #expect(args.contains("ExtractAudio+ffmpeg_o:-c:a alac"))
    }

    @Test func coverModes() throws {
        var request = Golden.request(.m4a, .single)
        request.options.cover = .original
        var args = try ArgumentBuilder.arguments(for: request, context: Golden.context)
        #expect(args.contains("--embed-thumbnail"))
        #expect(!args.contains("--exec"))
        request.options.cover = .square
        args = try ArgumentBuilder.arguments(for: request, context: Golden.context)
        #expect(args.contains { $0.contains("--cover --mode square") })
    }

    @Test func coverHookPathWithSpacePercentAndQuote() throws {
        var context = Golden.context
        context.coverHookExecutable = "/Users/x/yt-dlp UI/100% it's/Cratedigger"
        let args = try ArgumentBuilder.arguments(for: Golden.request(.m4a, .single), context: context)
        let exec = try #require(args.firstIndex(of: "--exec").map { args[$0 + 1] })
        #expect(exec == #"before_dl:'/Users/x/yt-dlp UI/100%% it'\''s/Cratedigger' --cover --mode auto %(thumbnails.:.filepath)#q"#)
    }

    @Test func subscriptionJobUsesLiteralNumberAndArchive() throws {
        var request = Golden.request(.m4a, .single, url: URL(string: "https://www.youtube.com/watch?v=abc123XYZ00")!, items: nil)
        request.explicitNumber = 215
        request.explicitDigits = 4
        let args = try ArgumentBuilder.arguments(for: request, context: Golden.context)
        #expect(args.contains("0215 - %(artist&{} - |)s%(title).150B.%(ext)s"))
        #expect(args.contains("215:%(track_number)s"))
        #expect(args.contains("%(channel)s:%(album)s"))
        #expect(args.contains("--download-archive"))
    }

    @Test func filtersBecomeOneMatchFilterAndMaxDownloads() throws {
        var request = Golden.request(.m4a, .channel)
        request.options.filters.minDuration = 60
        request.options.filters.titleExcludes = "#shorts"
        request.options.filters.maxDownloads = 3
        let args = try ArgumentBuilder.arguments(for: request, context: Golden.context)
        #expect(args.filter { $0 == "--match-filters" }.count == 1)
        #expect(args.contains("duration>=60&title!~='(?i)#shorts'"))
        #expect(Array(args.drop { $0 != "--max-downloads" }.prefix(2)) == ["--max-downloads", "3"])
        #expect(!args.contains("-I") && !args.contains("--playlist-items"))
    }

    @Test func paceDependsOnItemCount() throws {
        #expect(!(try ArgumentBuilder.arguments(for: Golden.request(.m4a, .channel, items: 50), context: Golden.context)).contains("--sleep-requests"))
        #expect(try ArgumentBuilder.arguments(for: Golden.request(.m4a, .channel, items: 51), context: Golden.context).contains("--sleep-requests"))
        // Three downloads from a 5,686-video channel are a small job: no sleeps.
        var few = Golden.request(.m4a, .channel, items: 5686)
        few.options.filters.maxDownloads = 3
        #expect(!(try ArgumentBuilder.arguments(for: few, context: Golden.context)).contains("--sleep-requests"))
        var gentle = Golden.request(.m4a, .playlist, items: 5)
        gentle.options.pace = .gentle
        let args = try ArgumentBuilder.arguments(for: gentle, context: Golden.context)
        #expect(Array(args.drop { $0 != "-t" }.prefix(2)) == ["-t", "sleep"])
    }

    @Test func extraArgumentsGoRightBeforeTheURL() throws {
        var request = Golden.request(.m4a, .single)
        request.options.extraArguments = "--limit-rate 1M --format-sort 'abr'"
        let args = try ArgumentBuilder.arguments(for: request, context: Golden.context)
        #expect(Array(args.suffix(6)) == ["--limit-rate", "1M", "--format-sort", "abr", "--", request.url.absoluteString])
        request.options.extraArguments = "--format 'ba"
        #expect(throws: ArgumentBuilderError.invalidExtraArguments) {
            try ArgumentBuilder.arguments(for: request, context: Golden.context)
        }
    }

    @Test func rejectsNonHTTPURLs() {
        let request = Golden.request(.m4a, .single, url: URL(string: "file:///etc/passwd")!)
        #expect(throws: ArgumentBuilderError.unsupportedURL) {
            try ArgumentBuilder.arguments(for: request, context: Golden.context)
        }
    }

    @Test func networkOptions() throws {
        var context = Golden.context
        context.network = NetworkOptions(rateLimit: "2M", proxy: "socks5://127.0.0.1:1080", cookies: .browser("firefox"))
        let args = try ArgumentBuilder.arguments(for: Golden.request(.mp4, .single), context: context)
        #expect(args.contains("--limit-rate") && args.contains("2M"))
        #expect(args.contains("socks5://127.0.0.1:1080"))
        #expect(Array(args.drop { $0 != "--cookies-from-browser" }.prefix(2)) == ["--cookies-from-browser", "firefox"])
    }

    @Test func vorbisCommentFormatsKeepTheSourceURLInTheComment() throws {
        func args(_ format: OutputFormat, flac: Bool = false, description: Bool = false) throws -> [String] {
            var request = Golden.request(format, .single, items: nil)
            if flac { request.options.losslessCodec = .flac }
            request.options.descriptionInComment = description
            return try ArgumentBuilder.arguments(for: request, context: Golden.context)
        }
        #expect(try args(.originalAudio).contains(":(?P<meta_description>)"))
        #expect(try args(.lossless, flac: true).contains(":(?P<meta_synopsis>)"))
        #expect(try !args(.lossless).contains(":(?P<meta_description>)"))
        #expect(try !args(.m4a).contains(":(?P<meta_description>)"))
        // Asking for the description in the comment wins.
        let described = try args(.originalAudio, description: true)
        #expect(described.contains("description:(?s)(?P<meta_comment>.+)") && !described.contains(":(?P<meta_description>)"))
    }

    @Test func playlistTagsUsePlaylistTitleAndStripSuffixes() throws {
        let args = try ArgumentBuilder.arguments(for: Golden.request(.m4a, .playlist, items: 12), context: Golden.context)
        #expect(args.contains("%(playlist_index)d:%(track_number)s"))
        #expect(args.contains("%(playlist_title)s:%(album)s"))
        #expect(args.contains(" - Topic$"))
        #expect(!args.contains("%(channel)s:%(album)s"))
    }

    @Test func singlesHaveNoTrackOrAlbumAndTidyCanBeOff() throws {
        var request = Golden.request(.m4a, .single)
        request.options.tidyTitles = false
        let args = try ArgumentBuilder.arguments(for: request, context: Golden.context)
        #expect(!args.contains { $0.contains("track_number") })
        #expect(!args.contains { $0.contains("%(album)s") })
        #expect(!args.contains("--replace-in-metadata"))
    }

    @Test func videoSubtitlesChaptersAndSponsorBlock() throws {
        var request = Golden.request(.mp4, .single)
        request.options.subtitles = SubtitleOptions(languages: ["en.*", "de"], includeAutomatic: true)
        request.options.embedChapters = false
        request.options.sponsorBlock = true
        let args = try ArgumentBuilder.arguments(for: request, context: Golden.context)
        #expect(args.contains("--write-auto-subs") && args.contains("en.*,de") && args.contains("--embed-subs"))
        #expect(args.contains("--no-embed-chapters"))
        #expect(Array(args.drop { $0 != "--sponsorblock-mark" }.prefix(2)) == ["--sponsorblock-mark", "all"])
        var music = Golden.request(.m4a, .single)
        music.options.sponsorBlock = true
        #expect(try ArgumentBuilder.arguments(for: music, context: Golden.context).contains("music_offtopic"))
    }

    @Test func copyCommandIsShellQuotedWithAbsoluteToolPath() throws {
        let args = try ArgumentBuilder.arguments(for: Golden.request(.m4a, .channel), context: Golden.context)
        let line = ArgumentBuilder.commandLine(arguments: args, tools: Golden.tools)
        #expect(line.hasPrefix("/TOOLS/yt-dlp --ignore-config --newline --progress"))
        #expect(line.contains("-P '/HOME/Music/Cratedigger/Discos Viajantes'"))
        #expect(try ShellQuote.split(line) == ["/TOOLS/yt-dlp"] + args)
    }
}
