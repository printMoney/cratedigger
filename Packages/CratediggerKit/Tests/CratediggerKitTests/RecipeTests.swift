import Foundation
import Testing
@testable import CratediggerKit

@Suite("ShellQuote")
struct ShellQuoteTests {
    @Test func plainArgumentsStayUnquoted() {
        #expect(ShellQuote.quote("--embed-metadata") == "--embed-metadata")
        #expect(ShellQuote.quote("/opt/homebrew/bin/yt-dlp") == "/opt/homebrew/bin/yt-dlp")
    }

    @Test func specialArgumentsAreSingleQuoted() {
        #expect(ShellQuote.quote("yt-dlp UI") == "'yt-dlp UI'")
        #expect(ShellQuote.quote("it's") == "'it'\\''s'")
        #expect(ShellQuote.quote("") == "''")
        #expect(ShellQuote.quote("=ls") == "'=ls'")
        #expect(ShellQuote.quote("ba[acodec^=mp4a]/b") == "'ba[acodec^=mp4a]/b'")
    }

    @Test func splitReadsBackWhatQuoteWrote() throws {
        let argv = ["yt-dlp", "-o", "%(title)s [%(id)s].%(ext)s", "it's", "a\"b", "back\\slash", "", "tab\there"]
        #expect(try ShellQuote.split(ShellQuote.commandLine(argv)) == argv)
    }

    @Test func splitHandlesQuotesAndEscapes() throws {
        #expect(try ShellQuote.split(#"--limit-rate 2M -S "res:1080, vcodec" 'a b' c\ d"#) == ["--limit-rate", "2M", "-S", "res:1080, vcodec", "a b", "c d"])
        #expect(try ShellQuote.split("   ") == [])
    }

    @Test func splitRejectsUnterminatedQuotes() {
        #expect(throws: ShellQuote.SplitError.unterminatedQuote) { try ShellQuote.split("--format 'ba") }
        #expect(throws: ShellQuote.SplitError.danglingEscape) { try ShellQuote.split("abc\\") }
    }

    @Test func detectsCommandRunningOptions() {
        #expect(ShellQuote.runsCommands(["--exec", "rm -rf x"]))
        #expect(!ShellQuote.runsCommands(["--limit-rate", "2M"]))
    }
}

@Suite("FilenameTemplates")
struct FilenameTemplateTests {
    let options = DownloadOptions()

    @Test func digitCountFromItemCount() {
        #expect(FilenameTemplates.digits(forCount: nil) == 2)
        #expect(FilenameTemplates.digits(forCount: 9) == 2)
        #expect(FilenameTemplates.digits(forCount: 214) == 3)
        #expect(FilenameTemplates.digits(forCount: 1284) == 4)
    }

    @Test func singlePlaylistChannelTemplates() {
        #expect(FilenameTemplates.template(numbering: .none, digits: 2, kind: .single, options: options)
            == "%(artist,uploader&{} - |)s%(title).150B.%(ext)s")
        #expect(FilenameTemplates.template(numbering: .playlistOrder, digits: 2, kind: .playlist, options: options)
            == "%(playlist_index)02d - %(artist&{} - |)s%(title).150B.%(ext)s")
        #expect(FilenameTemplates.template(numbering: .chronological, digits: 3, kind: .channel, options: options)
            == "%(n_entries+1-playlist_index)03d - %(artist&{} - |)s%(title).150B.%(ext)s")
    }

    @Test func explicitSubscriptionNumber() {
        #expect(FilenameTemplates.template(numbering: .explicit(215), digits: 4, kind: .single, options: options)
            == "0215 - %(artist&{} - |)s%(title).150B.%(ext)s")
    }

    @Test func idSuffixAndDatePrefix() {
        var o = options
        o.appendID = true
        o.datePrefix = true
        #expect(FilenameTemplates.template(numbering: .playlistOrder, digits: 2, kind: .playlist, options: o)
            == "%(playlist_index)02d - %(upload_date>%Y-%m-%d)s - %(artist&{} - |)s%(title).150B [%(id)s].%(ext)s")
        #expect(FilenameTemplates.template(numbering: .uploadDate, digits: 2, kind: .channel, options: options)
            == "%(upload_date>%Y-%m-%d)s - %(artist&{} - |)s%(title).150B.%(ext)s")
    }

    @Test func customTemplateNeverCreatesFolders() {
        var o = options
        o.customTemplate = "%(uploader)s/%(title)s"
        #expect(FilenameTemplates.template(numbering: .none, digits: 2, kind: .single, options: o) == "%(uploader)s⧸%(title)s.%(ext)s")
    }

    @Test func artistReleasesGetOneFolderPerAlbum() {
        #expect(FilenameTemplates.template(numbering: .playlistOrder, digits: 2, kind: .artistReleases, options: options)
            == "%(playlist_title)s/%(playlist_index)02d - %(artist&{} - |)s%(title).150B.%(ext)s")
    }

    @Test func automaticNumberingFollowsKind() {
        #expect(EffectiveNumbering.resolve(.automatic, kind: .channel, itemCount: 214, explicitNumber: nil) == .chronological)
        #expect(EffectiveNumbering.resolve(.automatic, kind: .album, itemCount: 9, explicitNumber: nil) == .playlistOrder)
        #expect(EffectiveNumbering.resolve(.automatic, kind: .single, itemCount: nil, explicitNumber: nil) == .none)
        #expect(EffectiveNumbering.resolve(.automatic, kind: .unknown, itemCount: 12, explicitNumber: nil) == .playlistOrder)
        #expect(EffectiveNumbering.resolve(.none, kind: .channel, itemCount: 3, explicitNumber: 7) == .explicit(7))
    }
}

@Suite("FolderNaming")
struct FolderNamingTests {
    @Test func sanitizesUnsafeCharacters() {
        #expect(FolderNaming.sanitize("AC/DC: Live") == "AC⧸DC： Live")
        #expect(FolderNaming.sanitize("..hidden.") == "hidden")
        #expect(FolderNaming.sanitize("Ca$h $HOME") == "Ca＄h ＄HOME")
        #expect(FolderNaming.sanitize("   ") == "Untitled")
    }

    @Test func limitsLengthByBytes() {
        let name = FolderNaming.sanitize(String(repeating: "日本", count: 100))
        #expect(name.utf8.count <= 120)
        #expect(!name.isEmpty)
    }

    @Test func stripsYouTubeTabSuffixes() {
        #expect(FolderNaming.stripTabSuffix("Discos Viajantes - Videos") == "Discos Viajantes")
        #expect(FolderNaming.stripTabSuffix("Grupo Raro - Topic") == "Grupo Raro")
        let base = URL(filePath: "/Music/Cratedigger")
        #expect(FolderNaming.destination(base: base, kind: .channel, collectionName: "Discos Viajantes - Videos").path()
            == "/Music/Cratedigger/Discos%20Viajantes/")
        #expect(FolderNaming.destination(base: base, kind: .single, collectionName: "X") == base)
    }
}

@Suite("MatchFilters")
struct MatchFilterTests {
    @Test func emptyFiltersGiveNothing() {
        #expect(MatchFilters.expression(for: FilterOptions()) == nil)
    }

    @Test func conditionsAreAndedInOneExpression() {
        var f = FilterOptions()
        f.uploadedOnOrAfter = "20200101"
        f.minDuration = 60
        f.maxDuration = 900
        #expect(MatchFilters.expression(for: f) == "upload_date>=20200101&duration>=60&duration<=900")
    }

    @Test func titleTextIsEscapedForRegexQuotesAndAmpersand() {
        var f = FilterOptions()
        f.titleContains = "Live (1974) & Rock's"
        #expect(MatchFilters.expression(for: f) == #"title~='(?i)Live \(1974\) \& Rock\'s'"#)
        f = FilterOptions()
        f.titleExcludes = "#shorts"
        #expect(MatchFilters.expression(for: f) == "title!~='(?i)#shorts'")
    }

    @Test func pickedItemsBecomeAnIDRegex() {
        var f = FilterOptions()
        f.selectedIDs = ["abc123XYZ00", "def-456_ghi"]
        #expect(MatchFilters.expressions(for: f, listOfLists: false) == ["id~='^(abc123XYZ00|def-456_ghi)$'"])
        f.selectedIDs = [] // nothing picked is not everything
        #expect(MatchFilters.expressions(for: f, listOfLists: false) == ["id~='^()$'"])
        #expect(MatchFilters.expressions(for: f, listOfLists: true) == ["id~='^()$'"])
    }

    @Test func invalidDatesAreIgnored() {
        var f = FilterOptions()
        f.uploadedOnOrAfter = "2020-01-01"
        #expect(MatchFilters.expression(for: f) == nil)
    }
}

@Suite("Presets")
struct PresetTests {
    @Test func builtInsCoverBothModesWithDefaults() {
        #expect(Preset.builtIns.count == 6)
        #expect(Preset.defaultPreset(for: .music).format == .m4a)
        #expect(Preset.defaultPreset(for: .video).format == .mp4)
        #expect(Set(Preset.builtIns.map(\.id)).count == 6)
    }

    @Test func exportImportRoundTrip() throws {
        var custom = Preset(id: "custom.1", name: "CDJ MP3", format: .mp3)
        custom.options.mp3Quality = .cbr320
        custom.options.cover = .square
        let data = try Preset.exportJSON(Preset.builtIns + [custom])
        #expect(try Preset.importJSON(data) == Preset.builtIns + [custom])
    }

    @Test func optionsDecodeToleratesMissingAndUnknownKeys() throws {
        let json = #"{"cover":"square","futureOption":true,"pace":"warp"}"#
        let options = try JSONDecoder().decode(DownloadOptions.self, from: Data(json.utf8))
        #expect(options.cover == .square)
        #expect(options.pace == .automatic)
        #expect(options.tidyTitles)
    }
}
