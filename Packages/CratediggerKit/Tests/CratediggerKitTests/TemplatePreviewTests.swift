import Foundation
import Testing
@testable import CratediggerKit

/// Expected strings were produced by yt-dlp 2026.10.26 itself
/// (`--load-info-json … --print filename -o <template>`), except where noted.
@Suite("TemplatePreview")
struct TemplatePreviewTests {
    func render(_ template: String, _ fields: [String: TemplateValue]) -> String {
        TemplatePreview.render(template, fields: fields)
    }

    static let ytdlpFields: [String: TemplateValue] = [
        "id": .string("BHcfpV8vUZU"), "ext": .string("m4a"), "title": .string("Grupo Raro - Noche de Luna (1974)"),
        "view_count": .int(214), "comment_count": .int(89), "like_count": .int(5), "upload_date": .string("20190412"),
        "timestamp": .int(1_555_070_400), "uploader": .string("Discos Viajantes"), "average_rating": .double(4.5),
    ]

    /// The three examples in SPEC §7, rendered from the templates the builder writes.
    @Test func specExamplesRenderExactly() {
        let options = DownloadOptions()
        func name(_ kind: LinkKind, _ numbering: EffectiveNumbering, digits: Int) -> String {
            let template = FilenameTemplates.template(numbering: numbering, digits: digits, kind: kind, options: options)
            return render(template, TemplatePreview.sampleFields(for: kind, ext: "m4a"))
        }
        #expect(name(.single, .none, digits: 2) == "Grupo Raro - Noche de Luna (1974).m4a")
        #expect(name(.playlist, .playlistOrder, digits: 2) == "07 - Grupo Raro - Noche de Luna (1974).m4a")
        #expect(name(.channel, .chronological, digits: 3) == "126 - Grupo Raro - Noche de Luna (1974).m4a")
        #expect(name(.artistReleases, .playlistOrder, digits: 2) == "Joyas Tropicales/07 - Grupo Raro - Noche de Luna (1974).m4a")
    }

    @Test func sanitisingMatchesYtDlp() {
        let fields: [String: TemplateValue] = ["title": .string(#"AC/DC: "Live" at 12:30? <yes> | no * \ end"#), "uploader": .string("X"), "ext": .string("m4a")]
        let expected = "X - AC⧸DC： ＂Live＂ at 12_30？ ＜yes＞ ｜ no ＊ ⧹ end.m4a"
        #expect(render("%(artist,uploader)s - %(title).150B.%(ext)s", fields) == expected)
        #expect(render("%(artist,uploader&{} - |)s%(title).150B.%(ext)s", fields) == expected)
        #expect(TemplatePreview.sanitize("a\u{7}b\nc") == "ab c")
        #expect(TemplatePreview.sanitize("") == "")
    }

    @Test func byteTruncationKeepsWholeCharacters() {
        let fields: [String: TemplateValue] = ["title": .string(String(repeating: "日本の歌", count: 30)), "uploader": .string("Y"), "ext": .string("m4a")]
        let expected = "Y - " + String(repeating: "日本の歌", count: 12) + "日本.m4a"
        #expect(render("%(artist,uploader)s - %(title).150B.%(ext)s", fields) == expected)
        #expect(TemplatePreview.truncate("aé", bytes: 2) == "a")
    }

    @Test func missingFieldsUseNAOrTheDefault() {
        let fields: [String: TemplateValue] = ["title": .string("Solo"), "ext": .string("m4a"), "duration": .double(213.4)]
        #expect(render("%(artist,uploader)s - %(title).150B.%(ext)s", fields) == "NA - Solo.m4a")
        #expect(render("%(artist,uploader&{} - |)s%(title).150B.%(ext)s", fields) == "Solo.m4a")
        #expect(render("%(playlist_index)s|%(duration)s|%(duration)d|%(title).5s|%(missing|dflt)s|%(missing)05d|%%|%(title)-12s|", fields)
            == "NA|213.4|213|Solo|dflt|NA|%|Solo        |")
    }

    @Test func numbersAndArithmetic() {
        #expect(render("%(view_count+1-comment_count)03d|%(view_count)s|%(view_count+1)d|%(like_count)05d|%(average_rating)s|%(average_rating)d|%(average_rating).2f", Self.ytdlpFields)
            == "126|214|215|00005|4.5|4|4.50")
    }

    @Test func datesFollowStrftime() {
        #expect(render("%(upload_date>%y%m%d)s|%(timestamp>%Y-%m-%d %H_%M)s|%(upload_date>%Y)s,%(missing>%Y|none)s", Self.ytdlpFields)
            == "190412|2019-04-12 12_00|2019,none")
    }

    @Test func replacementsAndAlternatives() {
        #expect(render("%(artist,uploader&by {}|anon)s|%(artist&{} - |)s|%(artist|)s|%(uploader&{}|x)s", Self.ytdlpFields)
            == "by Discos Viajantes|||Discos Viajantes")
    }

    @Test func widthPrecisionAndSigns() {
        #expect(render("%(title)10.4s|%(like_count)-4d|%(like_count)+d", Self.ytdlpFields) == "      Grup|5   |+5")
    }

    /// From yt-dlp's source (field_size_compat_map): a bare %(playlist_index)s is zero-padded.
    @Test func playlistIndexPadsToEntryCount() {
        #expect(render("%(playlist_index)s", ["playlist_index": .int(7), "n_entries": .int(214)]) == "007")
        #expect(render("%(playlist_index)s", ["playlist_index": .int(7)]) == "7")
    }

    @Test func literalsAndBrokenSpecsStayAsTyped() {
        #expect(render("100%% sure", [:]) == "100% sure")
        #expect(render("%(title)z and %(title)", ["title": .string("T")]) == "%(title)z and %(title)")
        #expect(render("50% off", [:]) == "50% off")
    }

    @Test func tagRulesPrepareRawProbedTitles() {
        let raw: [String: TemplateValue] = ["title": .string("Grupo Raro - Noche de Luna (1974) [Official Audio]"), "uploader": .string("Discos Viajantes")]
        let tidy = TemplatePreview.applyingTagRules(to: raw, options: DownloadOptions())
        #expect(tidy["artist"] == .string("Grupo Raro"))
        #expect(tidy["title"] == .string("Noche de Luna (1974)"))

        var untidy = DownloadOptions()
        untidy.tidyTitles = false
        #expect(TemplatePreview.applyingTagRules(to: raw, options: untidy)["title"] == .string("Noche de Luna (1974) [Official Audio]"))

        let dash = TemplatePreview.applyingTagRules(to: ["title": .string("Los Mirlos – Sonido Amazónico")], options: DownloadOptions())
        #expect(dash["artist"] == .string("Los Mirlos") && dash["title"] == .string("Sonido Amazónico"))
        let plain = TemplatePreview.applyingTagRules(to: ["title": .string("Cumbia del Sol (HD)")], options: DownloadOptions())
        #expect(plain["artist"] == nil && plain["title"] == .string("Cumbia del Sol"))
    }
}
