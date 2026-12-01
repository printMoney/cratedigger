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
    name() { printf '%s/%s' "$dest" "$(printf '%s' "$out" | sed -e 's/%(artist,uploader&{} - |)s%(title).150B/Song/' -e 's/%(playlist_index)02d - %(artist&{} - |)s%(title).150B/01 - Song/' -e "s/%(id\.-32:)s/$1/" -e 's/\.%(ext)s$//')"; }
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
            == ["-P", "/m", "-o", "%(title)s.%(ext)s", "-x", "-o", "%(title)s ~1A2B3C4D-%(id.-32:)s.%(ext)s", "--", "u"])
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
        // A file that was thrown away comes back, as one entry.
        try FileManager.default.removeItem(at: folder.appending(path: "Song.m4a"))
        await engine.retry(id)
        let again = try await waitUntil(engine, id) { $0.state.isFinished && $0.finished.last?.id == "aaaaaaaaaaa" }
        #expect(again.finished.map(\.id).sorted() == ["aaaaaaaaaaa", "bbbbbbbbbbb"])
    }

    /// yt-dlp 2026.11.23 on a name that doesn't fit (2026-12-01): an error for the file, but a
    /// crash for the cover, which would stop a list at the same item every time.
    @Test func tooLongNamesAreTriedAgainShorter() async throws {
        let folder = try temporaryFolder()
        let fake = try FakeYtDlp(Self.parseOutput + """
        case "$out" in
        *"%(title).100B ~"*) ;;
        *) echo 'Traceback (most recent call last):' >&2; echo '  File "yt_dlp/YoutubeDL.py", line 4540, in _write_thumbnails' >&2
           echo "OSError: [Errno 63] File name too long: '/tmp/x.jpg'" >&2; echo "[PYI-72105:ERROR] Failed to execute script '__main__' due to unhandled exception!" >&2; exit 1;;
        esac
        case "$out" in *"%(artist"*) echo "ERROR: unable to open for writing: [Errno 63] File name too long: 'x.m4a.part'" >&2; exit 1;; esac
        base="$dest/Short ~$(printf '%s' "$out" | sed -e 's/.* ~//' -e 's/-.*//')-x"; item abcdefghijk; printf new > "$base.m4a"; done_ abcdefghijk "$base.m4a"; exit 0
        """)
        let engine = try engine(fake)
        var long = try request(folder)
        long.options.customTemplate = "%(title)s by %(uploader)s"
        let job = try #require(await engine.waitForCompletion(of: await engine.enqueue(long, title: "Song")))
        #expect(job.state == .done && job.request.shorterNames == 2 && job.finished.map(\.filepath) == [folder.appending(path: "Short.m4a").path])
        #expect(FilenameTemplates.template(numbering: .chronological, digits: 4, kind: .channel, options: DownloadOptions(), shorter: 1)
            == "%(n_entries+1-playlist_index)04d - %(artist.:60&{} - |)s%(title).100B.%(ext)s")
        #expect(FilenameTemplates.template(numbering: .none, digits: 2, kind: .single, options: DownloadOptions(), shorter: 1)
            == "%(artist.:60,uploader.:60&{} - |)s%(title).100B.%(ext)s")
        #expect(FilenameTemplates.template(numbering: .none, digits: 2, kind: .single, options: DownloadOptions(), shorter: 2) == "%(title).100B.%(ext)s")
        // A name that is given anyway never makes the working name long.
        var again = try request(folder)
        again.fileName = String(repeating: "Long ", count: 45).trimmingCharacters(in: .whitespaces)
        let second = try FakeYtDlp(Self.parseOutput + """
        case "$out" in "Download ~"*) ;; *) exit 1;; esac
        base="$(name abcdefghijk)"; item abcdefghijk; printf new > "$base.m4a"; done_ abcdefghijk "$base.m4a"; exit 0
        """)
        let other = try self.engine(second)
        let done = try #require(await other.waitForCompletion(of: await other.enqueue(again, title: "Song")))
        #expect(done.finished.map { URL(filePath: $0.filepath).lastPathComponent } == [(again.fileName ?? "") + ".m4a"])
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

@Suite("M5 review: lists")
struct ReviewM5ListTests {
    static let ids = ["aaaaaaaaaaa", "bbbbbbbbbbb", "ccccccccccc", "ddddddddddd", "eeeeeeeeeee"]
    static let end = #"echo 'YTDLP_LIST {"id": "PLx", "webpage_url": "https://www.youtube.com/playlist?list=PLx"}'"#

    static func item(_ id: String, _ index: Int = 1, of count: Int = 5) -> String {
        "echo 'YTDLP_ITEM {\"id\": \"\(id)\", \"title\": \"\(id)\", \"playlist_index\": \(index), \"n_entries\": \(count)}'"
    }

    static func error(_ id: String, _ text: String = "Unable to download webpage: HTTP Error 503: Service Unavailable") -> String {
        "echo 'ERROR: [youtube] \(id): \(text)' >&2"
    }

    private func engine(_ fake: FakeYtDlp, _ paths: AppPaths) -> DownloadEngine {
        DownloadEngine(settings: EngineSettings(tools: fake.tools, paths: paths, coverHookExecutable: "/usr/bin/true", hardwareAV1: false))
    }

    private func playlist(_ paths: AppPaths, max: Int? = nil) -> JobRequest {
        var request = singleRequest(paths, url: "https://www.youtube.com/playlist?list=PLx", kind: .playlist, items: 5)
        request.options.filters.maxDownloads = max
        return request
    }

    private func runs(_ fake: FakeYtDlp) throws -> [String] {
        try String(contentsOf: fake.folder.appending(path: "args.txt"), encoding: .utf8).split(separator: "\n").map(String.init)
    }

    // MARK: 5 Retry

    @Test func aFailedListingIsTriedAgainAsAWhole() async throws {
        let fake = try FakeYtDlp("""
        echo "$@" >> "$dir/args.txt"
        if [ ! -f "$dir/online" ]; then
          echo 'ERROR: [youtube:tab] @discodelic: Unable to download webpage: HTTP Error 503: Service Unavailable' >&2
          exit 1
        fi
        case "$*" in *--match-filters*) \(Self.end); exit 0;; esac
        \(Self.item("aaaaaaaaaaa"))
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        \(Self.end)
        exit 0
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let id = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/@discodelic/videos", kind: .channel, items: 5), title: "Channel",
                                      expectedEntryIDs: Self.ids)
        #expect(await engine.waitForCompletion(of: id)?.state == .failed)
        FileManager.default.createFile(atPath: fake.folder.appending(path: "online").path, contents: nil)
        await engine.retry(id)
        let job = try #require(await engine.waitForCompletion(of: id))
        #expect(job.state == .done && job.finished.count == 1 && job.failures.isEmpty && job.diagnosis == nil)
        #expect(try runs(fake).last?.contains("--match-filters") == false)
    }

    @Test func onlyListsThatRanThroughRetryTheirFailedItems() async throws {
        let fake = try FakeYtDlp("""
        echo "$@" >> "$dir/args.txt"
        trap 'echo "ERROR: Interrupted by user" >&2; exit 1' INT
        [ ! -f "$dir/second" ] || { \(Self.end); exit 0; }
        touch "$dir/second"
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        \(Self.error("bbbbbbbbbbb"))
        \(Self.item("ccccccccccc", 3))
        sleep 30 & wait $!
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let id = await engine.enqueue(playlist(paths), title: "List", expectedEntryIDs: Self.ids)
        _ = try await waitUntil(engine, id) { $0.currentIndex == 3 }
        await engine.cancel(id)
        _ = try await waitUntil(engine, id) { $0.state == .cancelled }
        await engine.retry(id)
        let job = try #require(await engine.waitForCompletion(of: id))
        #expect(try runs(fake).last?.contains("--match-filters") == false) // C, D and E were never tried
        // Nothing was heard of B: its problem stays on the list.
        #expect(job.state == .done && job.failures.map(\.itemID) == ["bbbbbbbbbbb"] && job.failures.first?.pending == nil)
    }

    @Test func aListOfListsIsTriedAgainAsAWhole() async throws {
        let fake = try FakeYtDlp("""
        echo "$@" >> "$dir/args.txt"
        \(Self.item("aaaaaaaaaaa"))
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        echo 'YTDLP_LIST {"id": "OLAK5uy_a", "webpage_url": "https://www.youtube.com/playlist?list=OLAK5uy_a"}'
        if [ ! -f "$dir/second" ]; then
        touch "$dir/second"
        \(Self.error("bbbbbbbbbbb"))
        else
        \(Self.item("bbbbbbbbbbb"))
        \(FakeYtDlp.done("bbbbbbbbbbb", "b.m4a"))
        fi
        echo 'YTDLP_LIST {"id": "UCx", "webpage_url": "https://www.youtube.com/@x/releases"}'
        [ "$(ls "$dir" | grep -c b.m4a)" = 1 ]
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let id = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/@x/releases", kind: .artistReleases, items: 3), title: "Releases",
                                      expectedEntryIDs: ["OLAK5uy_a", "OLAK5uy_b", "OLAK5uy_c"])
        let first = try #require(await engine.waitForCompletion(of: id))
        #expect(first.state == .done && first.failures.map(\.itemID) == ["bbbbbbbbbbb"])
        await engine.retry(id)
        let second = try #require(await engine.waitForCompletion(of: id))
        #expect(second.state == .done && second.failures.isEmpty && second.finished.count == 2)
        #expect(try runs(fake).last?.contains("--match-filters") == false)
    }

    @Test func aPausedRetryGoesOnWithTheFailedItems() async throws {
        let fake = try FakeYtDlp("""
        echo "$@" >> "$dir/args.txt"
        trap 'echo "ERROR: Interrupted by user" >&2; exit 1' INT
        case "$*" in *'^(ccccccccccc)$'*)
        \(Self.item("ccccccccccc", 3))
        [ -f "$dir/second" ] || { touch "$dir/second"; sleep 30 & wait $!; }
        \(FakeYtDlp.done("ccccccccccc", "c.m4a"))
        \(Self.end)
        exit 0;; esac
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        \(FakeYtDlp.done("bbbbbbbbbbb", "b.m4a"))
        \(Self.error("ccccccccccc", "Unable to download webpage: HTTP Error 404: Not Found"))
        exit 101
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let id = await engine.enqueue(playlist(paths, max: 2), title: "List", expectedEntryIDs: Self.ids)
        _ = await engine.waitForCompletion(of: id)
        await engine.retry(id)
        let running = try await waitUntil(engine, id) { $0.currentIndex == 3 }
        #expect(running.failures.first?.pending == true && running.settledCount == 2) // being tried: not settled
        await engine.pause(id)
        let paused = try await waitUntil(engine, id) { $0.state == .paused }
        #expect(paused.retryIDs == ["ccccccccccc"] && paused.failures.count == 1)
        await engine.resume(id)
        let job = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(job.state == .done && job.finished.count == 3 && job.failures.isEmpty && job.retryIDs == nil)
    }

    @Test func anAutomaticSecondTryRemembersWhatItIsFor() async throws {
        let fake = try FakeYtDlp("""
        echo "$@" >> "$dir/args.txt"
        case "$*" in *'^(bbbbbbbbbbb)$'*) \(Self.error("bbbbbbbbbbb", "Unable to download API page: The read operation timed out")); exit 1;; esac
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        \(Self.error("bbbbbbbbbbb", "Unable to download webpage: HTTP Error 404: Not Found"))
        exit 101
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let id = await engine.enqueue(playlist(paths, max: 1), title: "List", expectedEntryIDs: Self.ids)
        _ = await engine.waitForCompletion(of: id)
        await engine.retry(id)
        for attempt in 1...2 {
            let waiting = try await waitUntil(engine, id) { $0.retryCounts?["network"] == attempt && $0.state == .queued }
            #expect(waiting.retryIDs == ["bbbbbbbbbbb"])
            await engine.resume(id)
        }
        let job = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(job.state == .failed && job.failures.map(\.diagnosis.kind) == [.network])
        #expect(try runs(fake).count == 4 && runs(fake).dropFirst().allSatisfy { $0.contains("^(bbbbbbbbbbb)$") })
        // Trying again asks for the same item, not for "one more of the list".
        await engine.retry(id)
        _ = try await waitUntil(engine, id) { $0.retryCounts?["network"] == 1 }
        #expect(try runs(fake).last?.contains("^(bbbbbbbbbbb)$") == true)
    }

    @Test func errorsWithoutAnIDBelongToTheItemInWork() async throws {
        let fake = try FakeYtDlp("""
        \(Self.item("aaaaaaaaaaa"))
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        \(Self.item("bbbbbbbbbbb", 2))
        echo 'ERROR: unable to download video data: HTTP Error 403: Forbidden' >&2
        \(Self.end)
        exit 1
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let job = try #require(await engine.waitForCompletion(of: await engine.enqueue(playlist(paths), title: "List", expectedEntryIDs: Self.ids)))
        #expect(job.state == .done && job.failures.map(\.itemID) == ["bbbbbbbbbbb"] && job.diagnosis?.action == .updateYtDlp)
    }

    // MARK: 6 half-way

    @Test(arguments: ["kill -KILL $$", "echo 'Traceback (most recent call last):' >&2; echo \"KeyError: 'filepath'\" >&2; exit 1"])
    func aListThatDiesIsNotDone(how: String) async throws {
        let fake = try FakeYtDlp("""
        \(Self.item("aaaaaaaaaaa", 1, of: 243))
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        \(Self.item("bbbbbbbbbbb", 2, of: 243))
        \(how)
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let id = await engine.enqueue(playlist(paths), title: "List", expectedEntryIDs: Self.ids)
        let job = try #require(await engine.waitForCompletion(of: id))
        #expect(job.state == .failed && job.finished.count == 1)
        #expect(job.diagnosis?.message.hasPrefix("yt-dlp stopped unexpectedly") == true)
        var running = job
        running.state = .downloading
        let notice = try #require(DownloadNotice.between(running, job))
        #expect(notice.kind == .failed && notice.title == "“List” stopped early" && notice.body.hasSuffix("1 file downloaded."))
    }

    @Test func aFullDiskStopsTheWholeList() async throws {
        let fake = try FakeYtDlp("""
        \(Self.item("aaaaaaaaaaa"))
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        \(Self.item("bbbbbbbbbbb", 2))
        echo 'ERROR: unable to open for writing: [Errno 28] No space left on device: x.part' >&2
        \(Self.item("ccccccccccc", 3))
        echo 'ERROR: unable to open for writing: [Errno 28] No space left on device: y.part' >&2
        \(Self.end)
        exit 1
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let job = try #require(await engine.waitForCompletion(of: await engine.enqueue(playlist(paths), title: "List", expectedEntryIDs: Self.ids)))
        #expect(job.state == .failed && job.diagnosis?.kind == .diskFull && job.finished.count == 1)
        #expect(job.failures.compactMap(\.itemID) == ["bbbbbbbbbbb", "ccccccccccc"])
    }

    @Test func aCrashNamesItsCause() async throws {
        let fake = try FakeYtDlp("""
        \(Self.item("aaaaaaaaaaa"))
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        \(Self.error("bbbbbbbbbbb"))
        echo 'Traceback (most recent call last):' >&2
        echo '  File "yt_dlp/YoutubeDL.py", line 4540, in _write_thumbnails' >&2
        echo "OSError: [Errno 28] No space left on device: '/tmp/x.jpg'" >&2
        exit 1
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let job = try #require(await engine.waitForCompletion(of: await engine.enqueue(playlist(paths), title: "List", expectedEntryIDs: Self.ids)))
        #expect(job.state == .failed && job.diagnosis?.kind == .diskFull && job.finished.count == 1)
    }

    /// The listing breaks off: the items after it were never tried.
    @Test func aListThatBreaksOffIsNotDone() async throws {
        let fake = try FakeYtDlp("""
        \(Self.item("aaaaaaaaaaa"))
        \(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))
        echo 'ERROR: [youtube:tab] PLx: Unable to download API page: HTTP Error 500: Internal Server Error' >&2
        exit 1
        """)
        let paths = try freshPaths()
        let engine = engine(fake, paths)
        let job = try #require(await engine.waitForCompletion(of: await engine.enqueue(playlist(paths), title: "List", expectedEntryIDs: Self.ids)))
        #expect(job.state == .failed && job.finished.count == 1)
        // One item alone never fails the list.
        let one = try FakeYtDlp("\(FakeYtDlp.done("aaaaaaaaaaa", "a.m4a"))\n\(Self.error("bbbbbbbbbbb", "HTTP Error 403: Forbidden"))\n\(Self.end)\nexit 1")
        let second = self.engine(one, try freshPaths())
        let done = try #require(await second.waitForCompletion(of: await second.enqueue(playlist(try freshPaths()), title: "List", expectedEntryIDs: Self.ids)))
        #expect(done.state == .done && done.failures.count == 1)
    }

    // MARK: 7 lists without IDs

    /// What yt-dlp 2026.11.23 says about https://c418.bandcamp.com/music (2026-12-01).
    @Test func bandcampDiscographiesHaveLinksInsteadOfIDs() throws {
        let collector = ProbeService.EntryCollector()
        #expect(collector.accept(#"{"url": "https://c418.bandcamp.com/album/wanderstop-fm"}"#) == 1)
        #expect(collector.accept(#"{"id": "x", "title": "X", "url": "https://example.com/x"}"#) == 2)
        #expect(collector.accept(#"{"title": "nothing to go by"}"#) == nil)
        let entries = collector.result().0
        #expect(entries.map(\.id) == ["https://c418.bandcamp.com/album/wanderstop-fm", "x"])
        #expect(entries.map(\.title) == ["wanderstop fm", "X"])
        let whole = Data(#"{"_type": "playlist", "id": "c418", "title": "Discography of c418", "entries": [{"_type": "url", "url": "https://c418.bandcamp.com/album/dief"}]}"#.utf8)
        guard case let .collection(list) = try ProbeParser.parse(whole) else { Issue.record("not a list"); return }
        #expect(list.entries.map(\.id) == ["https://c418.bandcamp.com/album/dief"])
    }

    /// Checked with yt-dlp 2026.11.23: exactly the picked album's tracks pass.
    @Test func picksByLink() {
        var filters = FilterOptions()
        filters.selectedIDs = ["https://c418.bandcamp.com/album/dief"]
        filters.minDuration = 60
        let pattern = #"'^(https://c418\.bandcamp\.com/album/dief)$'"#
        #expect(MatchFilters.expressions(for: filters, listOfLists: true) == ["url~=\(pattern)", "duration>=60&playlist_webpage_url~=\(pattern)"])
        #expect(MatchFilters.expressions(for: filters, listOfLists: false) == ["duration>=60&original_url~=\(pattern)"])
        filters.selectedIDs?.append("x")
        #expect(MatchFilters.expressions(for: filters, listOfLists: false) == ["duration>=60&id~='^(x)$'", "duration>=60&original_url~=\(pattern)"])
    }

    // MARK: 12 the list's name

    @Test func aListWithoutItsTitleIsAskedAgain() async throws {
        let fake = try FakeYtDlp("""
        case "$*" in
        *"-I 0"*) exit 1;;
        *--lazy-playlist*) echo '{"id": "aaaaaaaaaaa", "title": "A"}'; exit 0;;
        *) [ -f "$dir/broken" ] && { echo 'ERROR: [youtube:tab] @x: Unable to download API page: timed out' >&2; exit 1; }
           echo '{"_type": "playlist", "id": "UCx", "title": "Disco Delic - Videos", "channel": "Disco Delic", "entries": [{"id": "aaaaaaaaaaa"}]}'; exit 0;;
        esac
        """)
        let url = try #require(URL(string: "https://www.youtube.com/@x/videos"))
        guard case let .collection(list) = try await ProbeService(tools: fake.tools).probe(url, kind: .channel) else { Issue.record("not a list"); return }
        #expect(list.title == "Disco Delic - Videos" && list.entries.count == 1)
        FileManager.default.createFile(atPath: fake.folder.appending(path: "broken").path, contents: nil)
        await #expect(throws: ProbeError.self) { try await ProbeService(tools: fake.tools).probe(url, kind: .channel) }
    }
}

@Suite("M5 review: field")
@MainActor
struct ReviewM5FieldTests {
    let host = FakeHost()
    let field: SmartField
    static let first = "https://www.youtube.com/watch?v=BHcfpV8vUZU"
    static let second = "https://www.youtube.com/watch?v=vmZ4t9hwSdU"

    init() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/field-\(UUID().uuidString)")
        // Nothing is looked at on its own during these tests, like in the moment after pasting.
        field = SmartField(defaults: try #require(UserDefaults(suiteName: file.path)), debounce: .seconds(60))
        field.host = host
    }

    private func wait(_ what: Comment, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        Issue.record("waited too long: \(what)")
    }

    private func item(_ id: String) -> ProbeResult {
        var item = ProbeItem(id: id, title: "Song \(id)")
        item.categories = ["Music"]
        return .item(item)
    }

    private func answer(_ index: Int, _ result: ProbeResult) async throws {
        try await wait("probe \(index)") { host.probes.count > index }
        host.probes[index].answer.resume(returning: result)
    }

    private var addedURLs: [String] { host.added.flatMap { $0 }.map(\.request.url.absoluteString) }

    // MARK: 8 Return right after pasting

    @Test func returnRightAfterPastingDownloadsWhatWasPasted() async throws {
        field.text = Self.first
        field.download() // looks at it first
        #expect(field.startsWhenReady && host.added.isEmpty)
        try await answer(0, item("BHcfpV8vUZU"))
        // "Music" decides the mode: looked at once more for its preset.
        try await answer(1, item("BHcfpV8vUZU"))
        try await wait("first") { host.added.count == 1 }
        try await wait("cleared") { field.text.isEmpty }
        #expect(addedURLs == [Self.first] && !field.startsWhenReady)

        // Another link is on the card, and a new one is pasted over it. (The site's mode is known by now.)
        field.text = Self.first
        field.download()
        field.waitForDownload()
        try await answer(2, item("BHcfpV8vUZU"))
        try await wait("ready") { if case .ready = field.detection { true } else { false } }
        #expect(host.added.count == 1) // "Options…" was opened meanwhile: nothing starts on its own
        field.text = Self.second
        field.download()
        #expect(host.added.count == 1 && field.startsWhenReady)
        try await answer(3, item("vmZ4t9hwSdU"))
        try await wait("second") { host.added.count == 2 }
        #expect(addedURLs == [Self.first, Self.second])
    }

    @Test func aLinkThatCannotBeReadStartsNothingLater() async throws {
        field.text = Self.first
        field.download()
        try await wait("probe") { host.probes.count == 1 }
        host.probes[0].answer.resume(throwing: ProbeError.failed(nil))
        try await wait("failed") { if case .failed = field.detection { true } else { false } }
        #expect(!field.startsWhenReady)
        field.tryAgain()
        try await answer(1, item("BHcfpV8vUZU"))
        try await answer(2, item("BHcfpV8vUZU"))
        try await wait("ready") { if case .ready = field.detection { true } else { false } }
        #expect(host.added.isEmpty)
        // Plain words and an emptied field download nothing, whatever the card shows.
        field.text = "some words"
        field.download()
        field.text = ""
        field.download()
        #expect(host.added.isEmpty && field.detection == .idle)
    }

    @Test func anotherListOfTheChannelWaitsForTheButton() async throws {
        field.text = "https://www.youtube.com/@x/videos"
        field.download()
        try await wait("probe") { host.probes.count == 1 }
        field.choose(tab: .releases)
        #expect(!field.startsWhenReady)
    }

    // MARK: 15 ✕ while links are being read

    @Test func clearingStopsABatch() async throws {
        field.text = "\(Self.first) \(Self.second)"
        field.download()
        #expect(field.isAdding)
        try await wait("probe") { host.probes.count == 1 }
        field.reset()
        #expect(!field.isAdding && field.text.isEmpty)
        host.probes[0].answer.resume(returning: item("BHcfpV8vUZU"))
        try await Task.sleep(for: .milliseconds(80))
        #expect(host.added.isEmpty && host.probes.count == 1 && host.unreadable.isEmpty)
        // The field works on.
        host.instant = { _ in throw ProbeError.failed(nil) }
        field.text = "\(Self.first) \(Self.second)"
        field.download()
        try await wait("reported") { host.unreadable.count == 2 }
        #expect(!field.isAdding)
    }
}

@Suite("M5 review: smaller ones")
struct ReviewM5SmallTests {
    // MARK: 13

    @Test func theSameDownloadEntersTheQueueOnce() async throws {
        let fake = try FakeYtDlp("trap 'exit 1' INT\nsleep 30 & wait $!")
        let (engine, paths) = try fake.engine()
        let first = await engine.enqueue(singleRequest(paths), title: "A", once: true)
        #expect(await engine.enqueue(singleRequest(paths), title: "A", once: true) == first)
        var other = singleRequest(paths)
        other.format = .mp3
        let mp3 = await engine.enqueue(other, title: "A", once: true)
        #expect(mp3 != first)
        for id in [first, mp3] { await engine.cancel(id) }
        _ = try await waitUntil(engine, first) { $0.state.isFinished }
        #expect(await engine.enqueue(singleRequest(paths), title: "A", once: true) != first) // cancelled: a new one
        await engine.pauseAll()
    }

    // MARK: 14

    @Test func onlyOneCopyUsesAHome() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/lock-\(UUID().uuidString)/Application Support/instance.lock")
        var lock = InstanceLock(file: file)
        #expect(lock != nil && InstanceLock.holder(of: file) == getpid())
        // flock belongs to the open file, so a second open in the same process counts, too.
        #expect(InstanceLock(file: file) == nil)
        lock = nil
        #expect(InstanceLock(file: file) != nil) // released with its holder
        // A folder that can't be written to never keeps the app from starting.
        #expect(InstanceLock(file: URL(filePath: "/dev/null/instance.lock")) != nil)
        #expect(AppPaths.rooted(at: URL(filePath: "/tmp/home")).instanceLock.path == "/tmp/home/Application Support/instance.lock")
        _ = lock
    }

    // MARK: 15

    @Test func aProcessStoppedBeforeItExistsNeverRuns() async throws {
        let fake = try FakeYtDlp("trap '' INT\nsleep 5\ntouch \"$dir/ran\"")
        let handle = ProcessHandle()
        handle.forceStop()
        let started = ContinuousClock.now
        let exit = try await JobRunner.run(executable: URL(filePath: fake.tools.ytDlp), arguments: [], environment: [:], handle: handle) { _ in }
        #expect(exit.signaled && ContinuousClock.now - started < .seconds(4))
    }

    @Test func passwordsNeverReachLogsOrMessages() throws {
        #expect(ArgumentBuilder.redacted(["-psecret", "-u", "me", "--passw", "secret", "--video-pass=secret", "--add-headers", "Cookie: secret",
                                          "--proxy", "http://me:p@ss/word@proxy.test:8080", "--proxy=socks5://me:secret@proxy.test", "-x", "-P", "/Music", "--print", "x"])
            == ["-p•••", "-u", "•••", "--passw", "•••", "--video-pass=•••", "--add-headers", "•••",
                "--proxy", "http://•••@proxy.test:8080", "--proxy=socks5://•••@proxy.test", "-x", "-P", "/Music", "--print", "x"])
        #expect(ArgumentBuilder.redactedLine("WARNING: http://me:p@ss@proxy.test:8080 refused") == "WARNING: http://•••@proxy.test:8080 refused")
        #expect(ArgumentBuilder.redactedLine("https://www.youtube.com/@discodelic/videos") == "https://www.youtube.com/@discodelic/videos")
        let diagnosis = try #require(ErrorInterpreter.diagnose(line: "ERROR: Unable to connect to proxy http://me:secret@proxy.test: Connection refused"))
        #expect(!diagnosis.line.contains("secret") && !diagnosis.message.contains("secret"))
    }

    @Test(arguments: [("1,500K", nil), ("1.500", nil), ("1,500,000", nil), ("2Mbps", nil), ("2 Mb/s", nil), ("500kbps", nil), ("2MBps", "2M"), ("2 mb/s", "2M"), ("1.25M", "1.25M"),
                      ("10000K", "10000K")] as [(String, String?)])
    func ambiguousSpeedsAreNotGuessed(text: String, expected: String?) {
        #expect(InputCheck.rateLimit(text) == expected, "\(text)")
    }

    @Test(arguments: [("http://[2001:db8:0:0:0:0:0:1]:8080", true), ("[::1]:8080", true), ("socks://127.0.0.1:1080", true), ("2001:db8::1", false), ("http://1.2.3.4:80:90", false)])
    func proxyAddresses(text: String, fine: Bool) {
        #expect((InputCheck.proxy(text) != nil) == fine, "\(text)")
    }
}
