import Foundation
import Testing
@testable import CratediggerKit

/// Regression tests for the M5 review (numbers = findings in docs/PLAN.md).
@Suite("M5 review: files")
struct ReviewM5FileTests {
    /// Reads `-o` and the destination; `name <id>` is the path yt-dlp would write (without extension)
    /// for an item called "Song".
    static let parseOutput = #"""
    out=""; dest=""; all="$*"
    while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift;; -P) case "$2" in temp:*) ;; *) dest="$2";; esac; shift;; esac; shift; done
    name() { printf '%s/%s' "$dest" "$(printf '%s' "$out" | sed -e 's/%(artist,uploader&{} - |)s%(title).150B/Song/' -e 's/%(playlist_index)02d - %(artist&{} - |)s%(title).150B/01 - Song/' -e "s/%(id).32B/$1/" -e 's/\.%(ext)s$//')"; }
    item() { echo "YTDLP_ITEM {\"id\": \"$1\", \"title\": \"Song\", \"webpage_url\": \"https://www.youtube.com/watch?v=$1\"}"; echo 'YTDLP_PROGRESS {"status": "finished", "downloaded_bytes": 3, "total_bytes": 3}'; }
    done_() { echo "YTDLP_DONE {\"id\": \"$1\", \"title\": \"Song\", \"filepath\": \"$2\", \"ext\": \"m4a\", \"acodec\": \"mp4a.40.2\"}"; }

    """#

    private func engine(_ fake: FakeYtDlp, _ paths: AppPaths? = nil) throws -> DownloadEngine {
        DownloadEngine(settings: EngineSettings(tools: fake.tools, paths: try paths ?? freshPaths(), coverHookExecutable: "/usr/bin/true", hardwareAV1: false))
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/m5-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func write(_ text: String, _ name: String, in folder: URL) throws {
        try Data(text.utf8).write(to: folder.appending(path: name))
    }

    private func read(_ name: String, in folder: URL) -> String? {
        try? String(contentsOf: folder.appending(path: name), encoding: .utf8)
    }

    private func names(in folder: URL) throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).map(\.precomposedStringWithCanonicalMapping).sorted()
    }

    private func request(_ folder: URL, _ url: String = "https://www.youtube.com/watch?v=abcdefghijk", kind: LinkKind = .single,
                         format: OutputFormat = .m4a) throws -> JobRequest {
        JobRequest(url: try #require(URL(string: url)), kind: kind, site: .youtube, format: format, destinationFolder: folder.path)
    }

    // MARK: 1 files that were there before

    /// The fake does what yt-dlp does: a file of that name with the source's extension is taken
    /// for the download, converted and deleted; a picture is taken for the cover and deleted.
    @Test func yourFilesAreNeverTakenForTheDownload() async throws {
        let folder = try temporaryFolder()
        for name in ["Song.webm", "Song.m4a", "Song.jpg"] { try write("mine", name, in: folder) }
        let fake = try FakeYtDlp(Self.parseOutput + """
        base="$(name abcdefghijk)"
        item abcdefghijk
        rm -f "$base.webm" "$base.jpg"
        printf new > "$base.m4a"
        done_ abcdefghijk "$base.m4a"
        exit 0
        """)
        let engine = try engine(fake)
        let job = try #require(await engine.waitForCompletion(of: await engine.enqueue(try request(folder), title: "Song")))
        #expect(job.state == .done)
        #expect(job.finished.map(\.filepath) == [folder.appending(path: "Song [abcdefghijk].m4a").path])
        #expect(try names(in: folder) == ["Song [abcdefghijk].m4a", "Song.jpg", "Song.m4a", "Song.webm"])
        for name in ["Song.webm", "Song.m4a", "Song.jpg"] { #expect(read(name, in: folder) == "mine") }
        #expect(read("Song [abcdefghijk].m4a", in: folder) == "new")
        // The log and the Library know the final name only.
        let log = try #require(await engine.log(for: job.id))
        #expect(log.lines.contains("[done] " + folder.appending(path: "Song [abcdefghijk].m4a").path))
        // "Copy Command" shows the plain name.
        let command = try #require(await engine.arguments(for: job.id))
        #expect(!command.contains { $0.contains(Placement.marker(for: job.id)) })
    }

    @Test func aSecondPresetGetsANameOfItsOwn() async throws {
        let folder = try temporaryFolder()
        let fake = try FakeYtDlp(Self.parseOutput + """
        base="$(name abcdefghijk)"
        item abcdefghijk
        printf "$all" > "$base.m4a"
        printf cover > "$base.jpg"; printf subtitles > "$base.en.vtt"
        done_ abcdefghijk "$base.m4a"
        exit 0
        """)
        let engine = try engine(fake)
        _ = await engine.waitForCompletion(of: await engine.enqueue(try request(folder), title: "Song"))
        #expect(try names(in: folder) == ["Song.en.vtt", "Song.jpg", "Song.m4a"])
        let first = try #require(read("Song.m4a", in: folder))
        _ = await engine.waitForCompletion(of: await engine.enqueue(try request(folder, format: .lossless), title: "Song"))
        #expect(try names(in: folder) == ["Song (ALAC).en.vtt", "Song (ALAC).jpg", "Song (ALAC).m4a", "Song.en.vtt", "Song.jpg", "Song.m4a"])
        #expect(read("Song.m4a", in: folder) == first)
        // A third time, and a fourth.
        for _ in 1...2 { _ = await engine.waitForCompletion(of: await engine.enqueue(try request(folder, format: .lossless), title: "Song")) }
        #expect(try names(in: folder).filter { $0.hasSuffix("m4a") } == ["Song (2).m4a", "Song (ALAC).m4a", "Song [abcdefghijk].m4a", "Song.m4a"])
    }

    @Test func twoSongsOfTheSameNameInOneJob() async throws {
        let folder = try temporaryFolder()
        // No pause between the items: yt-dlp doesn't wait for the app to rename anything.
        let fake = try FakeYtDlp(Self.parseOutput + """
        for id in aaaaaaaaaaa bbbbbbbbbbb; do
        base="$(name $id)"; item $id
        [ -e "$base.m4a" ] || printf $id > "$base.m4a"
        done_ $id "$base.m4a"
        done
        exit 0
        """)
        let engine = try engine(fake)
        let job = try #require(await engine.waitForCompletion(of: await engine.enqueue(try request(folder), title: "Page")))
        #expect(job.finished.count == 2)
        #expect(read("Song.m4a", in: folder) == "aaaaaaaaaaa" && read("Song [bbbbbbbbbbb].m4a", in: folder) == "bbbbbbbbbbb")
    }

    @Test func placingNeverOverwrites() throws {
        let folder = try temporaryFolder()
        let marker = Placement.marker(for: UUID())
        // Names come back decomposed from some volumes, and two capitalisations are one name.
        let working = "Café\(marker)-x".decomposedStringWithCanonicalMapping
        for name in ["\(working).m4a", "\(working).en.vtt"] { try write("new", name, in: folder) }
        for name in ["CAFÉ.m4a", "Café [x].en.vtt"] { try write("old", name, in: folder) }
        let path = Placement.place(folder.appending(path: "Café\(marker)-x.m4a").path, marker: marker) { _ in [" [x]"] }
        #expect(URL(filePath: path).lastPathComponent.precomposedStringWithCanonicalMapping == "Café (2).m4a") // the subtitles of "[x]" are taken too
        #expect(try names(in: folder) == ["CAFÉ.m4a", "Café (2).en.vtt", "Café (2).m4a", "Café [x].en.vtt"].sorted())
        #expect(read("CAFÉ.m4a", in: folder) == "old")
        // Not a working name: left alone.
        #expect(Placement.place(folder.appending(path: "CAFÉ.m4a").path, marker: marker) { _ in [] } == folder.appending(path: "CAFÉ.m4a").path)
    }

    @Test func workingNamesOnlyChangeTheTemplate() throws {
        let id = try #require(UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000000"))
        #expect(Placement.working(["-P", "/m", "-o", "%(title)s.%(ext)s", "-x", "--", "u"], job: id)
            == ["-P", "/m", "-o", "%(title)s ~1A2B3C4D-%(id).32B.%(ext)s", "-x", "--", "u"])
        #expect(Placement.working(["-x", "--", "u"], job: id) == ["-x", "--", "u"])
        var request = try request(URL(filePath: "/m"))
        #expect(Placement.applies(to: request))
        request.options.extraArguments = "--exec 'open {}'"
        #expect(!Placement.applies(to: request))
        request.replaces = "/m/a.m4a"
        #expect(Placement.applies(to: request))
    }

    @Test func aListFinishesWhatAKilledRunLeft() async throws {
        let folder = try temporaryFolder()
        let request = try request(folder, "https://www.youtube.com/playlist?list=PLx", kind: .playlist)
        var job = DownloadJob(request: request, title: "List")
        job.state = .downloading
        let marker = Placement.marker(for: job.id)
        try write("song", "01 - Song\(marker)-aaaaaaaaaaa.m4a", in: folder)
        try write("unknown", "02 - Song\(marker)-bbbbbbbbbbb.m4a", in: folder) // not in the archive: may be incomplete
        try write("youtube aaaaaaaaaaa\n", AppInfo.archiveFileName, in: folder)
        // Half a copy to another disk: its original is still among the partial files.
        let paths = try freshPaths()
        let partial = paths.partialFolder(forJob: job.id)
        try FileManager.default.createDirectory(at: partial, withIntermediateDirectories: true)
        try write("whole", "03 - Song\(marker)-ccccccccccc.m4a", in: partial)
        try write("ha", "03 - Song\(marker)-ccccccccccc.m4a", in: folder)
        let fake = try FakeYtDlp("exit 0")
        let engine = try engine(fake, paths)
        await engine.restore([job])
        await engine.resume(job.id)
        let done = try #require(await engine.waitForCompletion(of: job.id))
        #expect(done.finished.map(\.id) == ["aaaaaaaaaaa"] && done.finished.first?.filepath == folder.appending(path: "01 - Song.m4a").path)
        #expect(read("01 - Song.m4a", in: folder) == "song")
        #expect(try names(in: folder).contains { $0.contains("bbbbbbbbbbb") } && !names(in: folder).contains { $0.contains("ccccccccccc") })
    }

    /// Finished files have their final names by now, so yt-dlp wouldn't recognise them.
    @Test func anotherRunSkipsWhatIsFinished() async throws {
        let folder = try temporaryFolder()
        let fake = try FakeYtDlp(Self.parseOutput + """
        echo "$all" >> "$dir/args.txt"
        case "$all" in *"id!~='^(aaaaaaaaaaa)\\$'"*) ids="bbbbbbbbbbb";; *) ids="aaaaaaaaaaa"; code=1;; esac
        for id in $ids; do base="$(name $id)"; item $id; printf $id > "$base.m4a"; done_ $id "$base.m4a"; done
        [ -z "$code" ] || echo 'ERROR: [youtube] bbbbbbbbbbb: Some failure' >&2
        exit ${code:-0}
        """)
        let engine = try engine(fake)
        var search = try request(folder, "https://www.youtube.com/results?search_query=x", kind: .search)
        search.options.filters.minDuration = 60
        let id = await engine.enqueue(search, title: "Search")
        _ = await engine.waitForCompletion(of: id)
        await engine.retry(id)
        let job = try await waitUntil(engine, id) { $0.state == .done && $0.finished.count == 2 }
        #expect(job.finished.map(\.id) == ["aaaaaaaaaaa", "bbbbbbbbbbb"])
        #expect(try names(in: folder) == ["Song [bbbbbbbbbbb].m4a", "Song.m4a"])
        let runs = try String(contentsOf: fake.folder.appending(path: "args.txt"), encoding: .utf8).split(separator: "\n")
        #expect(runs.last?.contains("--match-filters duration>=60&id!~='^(aaaaaaaaaaa)$'") == true)
    }

    // MARK: 2 Download Again

    @Test func downloadAgainTakesOnlyItsOwnItemOfAPage() async throws {
        let folder = try temporaryFolder()
        let page = "https://archive.org/details/some_lp"
        var list = DownloadJob(request: try request(folder, page, kind: .playlist), title: "Some LP")
        for n in 1...3 {
            try write("track \(n)", "0\(n) - Track \(n).m4a", in: folder)
            list.finished.append(FinishedItem(id: "some_lp/track\(n).flac", title: "Track \(n)", filepath: folder.appending(path: "0\(n) - Track \(n).m4a").path,
                                              ext: "m4a", isReencode: false, page: page))
        }
        list.state = .done
        let request = try #require(Redownload.request(for: list.finished[1], in: list, as: .m4a, options: DownloadOptions()))
        let context = BuildContext(tools: ToolPaths(ytDlp: "y", ffmpeg: "f", ffprobe: "p", deno: "d"), coverHookExecutable: "c", tempFolder: "/t")
        let arguments = try ArgumentBuilder.arguments(for: request, context: context)
        let filter = try #require(arguments.firstIndex(of: "--match-filters"))
        #expect(arguments[filter + 1] == #"id~='^some_lp/track2\.flac$'"#)
        // Even if yt-dlp delivers the whole page, only the right item takes the old file's place.
        let fake = try FakeYtDlp(Self.parseOutput + """
        for n in 1 2 3; do
        base="$(name track$n)"
        echo "YTDLP_ITEM {\\"id\\": \\"some_lp/track$n.flac\\", \\"title\\": \\"Track $n\\", \\"webpage_url\\": \\"\(page)\\"}"
        printf "new $n" > "$base.m4a"
        done_ "some_lp/track$n.flac" "$base.m4a"
        done
        exit 0
        """)
        let engine = try engine(fake)
        await engine.restore([list])
        _ = await engine.waitForCompletion(of: await engine.enqueue(request, title: "Track 2"))
        #expect((1...3).map { read("0\($0) - Track \($0).m4a", in: folder) } == ["track 1", "new 2", "track 3"])
    }

    @Test func aPageWithoutTheItemIsAFailure() async throws {
        let folder = try temporaryFolder()
        try write("old", "Song.m4a", in: folder)
        let fake = try FakeYtDlp("exit 0")
        let engine = try engine(fake)
        var again = try request(folder)
        again.onlyID = "abcdefghijk"
        again.replaces = folder.appending(path: "Song.m4a").path
        let job = try #require(await engine.waitForCompletion(of: await engine.enqueue(again, title: "Song")))
        #expect(job.state == .failed && job.diagnosis?.message.contains("doesn't offer this item") == true)
        #expect(read("Song.m4a", in: folder) == "old")
        let plain = try #require(await engine.waitForCompletion(of: await engine.enqueue(try request(folder, "https://example.com/page"), title: "Page")))
        #expect(plain.state == .failed)
    }

    @Test func downloadAgainTwiceFromOnePageIsTwoDownloads() throws {
        let folder = URL(filePath: "/m", directoryHint: .isDirectory)
        var first = try request(folder, "https://archive.org/details/some_lp")
        first.onlyID = "a"
        var second = first
        second.onlyID = "b"
        var running = DownloadJob(request: first, title: "A")
        #expect(Redownload.queued(first, in: [running]) == running.id)
        #expect(Redownload.queued(second, in: [running]) == nil)
        running.state = .done
        #expect(Redownload.queued(first, in: [running]) == nil)
    }

    // MARK: 3 another folder

    @Test func anotherFolderKeepsTheRules() async throws {
        let first = try temporaryFolder(), second = try temporaryFolder()
        try write("mine", "Song.m4a", in: second)
        try write("old", "Song.m4a", in: first)
        let fake = try FakeYtDlp(Self.parseOutput + """
        case "$dest" in "\(first.path)"*) echo "ERROR: unable to open for writing: [Errno 13] Permission denied: 'x.part'" >&2; exit 1;; esac
        base="$(name abcdefghijk)"; item abcdefghijk; printf new > "$base.m4a"; done_ abcdefghijk "$base.m4a"; exit 0
        """)
        let engine = try engine(fake)
        var again = try request(first)
        again.replaces = first.appending(path: "Song.m4a").path
        let id = await engine.enqueue(again, title: "Song")
        _ = await engine.waitForCompletion(of: id)
        await engine.retry(id, in: second)
        let done = try await waitUntil(engine, id) { $0.state == .done }
        #expect(done.finished.map(\.filepath) == [second.appending(path: "Song [abcdefghijk].m4a").path])
        #expect(read("Song.m4a", in: second) == "mine" && read("Song.m4a", in: first) == "old")
    }

    @Test func listsKeepAFolderOfTheirOwnAndWhatTheyHave() async throws {
        let first = try temporaryFolder().appending(path: "Some List", directoryHint: .isDirectory), second = try temporaryFolder()
        try FileManager.default.createDirectory(at: first, withIntermediateDirectories: true)
        try write("song", "01 - Song.m4a", in: first)
        try write("youtube aaaaaaaaaaa\nyoutube gone0000000\n", AppInfo.archiveFileName, in: first)
        var job = DownloadJob(request: try request(first, "https://www.youtube.com/playlist?list=PLx", kind: .playlist), title: "List")
        job.finished = [FinishedItem(id: "aaaaaaaaaaa", title: "Song", filepath: first.appending(path: "01 - Song.m4a").path, isReencode: false),
                        FinishedItem(id: "gone0000000", title: "Gone", filepath: first.appending(path: "02 - Gone.m4a").path, isReencode: false)]
        job.state = .failed
        let engine = try engine(FakeYtDlp("exit 0"))
        await engine.restore([job])
        await engine.retry(job.id, in: second)
        let done = try await waitUntil(engine, job.id) { $0.state == .done }
        let folder = second.appending(path: "Some List", directoryHint: .isDirectory)
        #expect(URL(filePath: done.request.destinationFolder).path == folder.path)
        #expect(read(AppInfo.archiveFileName, in: folder) == "youtube aaaaaaaaaaa\n")
    }

    // MARK: 11 tags

    @Test func downloadAgainKeepsThePlaceInTheAlbum() throws {
        let channel = DownloadJob(request: try request(URL(filePath: "/m/X"), "https://www.youtube.com/@x/videos", kind: .channel), title: "X")
        var item = FinishedItem(id: "abcdefghijk", title: "Song", filepath: "/m/X/243 - A - B.m4a", ext: "m4a", isReencode: false,
                                page: "https://www.youtube.com/watch?v=abcdefghijk")
        item.tags = ["album": #"Back\slash & "quotes""#, "album_artist": "Disco Delic", "track": "243/243", "title": "Song"]
        let files = FileLookup(exists: { _ in true }, whereFrom: { _ in [] })
        let context = BuildContext(tools: ToolPaths(ytDlp: "y", ffmpeg: "f", ffprobe: "p", deno: "d"), coverHookExecutable: "c", tempFolder: "/t")
        let request = try #require(Redownload.request(for: item, in: channel, as: .mp3, options: DownloadOptions(), files: files))
        let arguments = try ArgumentBuilder.arguments(for: request, context: context)
        let album = try #require(arguments.firstIndex(of: "album"))
        #expect(Array(arguments[(album - 1)...(album + 2)]) == ["--replace-in-metadata", "album", "(?s)^.*$", #"Back\\slash & "quotes""#])
        #expect(arguments.contains("Disco Delic") && arguments.contains("243:%(track_number)s"))
        // A video has no album, and a plain single keeps what its page says.
        #expect(Redownload.request(for: item, in: channel, as: .mp4, options: DownloadOptions(), files: files)?.literalTags == nil)
        let single = DownloadJob(request: try self.request(URL(filePath: "/m")), title: "Song")
        #expect(Redownload.request(for: item, in: single, as: .mp3, options: DownloadOptions(), files: files)?.literalTags == nil)
    }
}
