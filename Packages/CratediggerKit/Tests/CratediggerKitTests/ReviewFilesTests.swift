import Foundation
import Testing
@testable import CratediggerKit

/// Regression tests for the small review of the code that names, moves, replaces and saves
/// files (2026-12-01; numbers = findings in docs/PLAN.md).
@Suite("Small review: files")
struct ReviewFilesTests {
    /// Like yt-dlp: `file <id>` is the working file in the destination, `part <id>` the same in temp (no extension).
    static let parse = #"""
    for last; do :; done
    id="${last##*=}"; out=""; dest=""; temp=""
    while [ $# -gt 0 ]; do case "$1" in -o) out="$2"; shift;; -P) case "$2" in temp:*) temp="${2#temp:}";; *) dest="$2";; esac; shift;; esac; shift; done
    mark=$(printf '%s' "$out" | sed -n 's/.*\( ~[0-9A-F]\{8\}\)-.*/\1/p')
    file() { printf '%s/Song%s-%s' "$dest" "$mark" "$1"; }
    part() { printf '%s/Song%s-%s' "$temp" "$mark" "$1"; }
    item() { echo "YTDLP_ITEM {\"id\": \"$1\", \"title\": \"Song\", \"webpage_url\": \"https://www.youtube.com/watch?v=$1\"}"; }
    done_() { echo "YTDLP_DONE {\"id\": \"$1\", \"title\": \"Song\", \"filepath\": \"$2\", \"ext\": \"m4a\", \"acodec\": \"mp4a.40.2\"}"; }

    """#

    private func engine(_ fake: FakeYtDlp, _ paths: AppPaths) -> DownloadEngine {
        DownloadEngine(settings: EngineSettings(tools: fake.tools, paths: paths, coverHookExecutable: "/usr/bin/true", hardwareAV1: false))
    }

    private func temporaryFolder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appending(path: "cratedigger-tests/rf-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private func request(_ folder: URL, _ id: String = "abcdefghijk", kind: LinkKind = .single, format: OutputFormat = .m4a) throws -> JobRequest {
        let url = kind == .single ? "https://www.youtube.com/watch?v=\(id)" : "https://www.youtube.com/playlist?list=\(id)"
        return JobRequest(url: try #require(URL(string: url)), kind: kind, site: .youtube, format: format, destinationFolder: folder.path)
    }

    private func names(_ folder: URL) -> [String] {
        ((try? FileManager.default.subpathsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    private func text(_ url: URL) -> String? { try? String(contentsOf: url, encoding: .utf8) }

    private func write(_ text: String, _ name: String, in folder: URL, made: Date? = nil) throws {
        let file = folder.appending(path: name)
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: file)
        if let made { try FileManager.default.setAttributes([.creationDate: made], ofItemAtPath: file.path) }
    }

    // MARK: 1 conversions that were stopped

    @Test func halfConvertedFilesAreConvertedAgain() throws {
        let partial = try temporaryFolder()
        let early = Date(timeIntervalSinceNow: -100), late = Date(timeIntervalSinceNow: -10)
        try write("source", "A ~1-x.webm", in: partial, made: early)
        try write("half", "A ~1-x.mp3", in: partial, made: late)
        try write("cover", "A ~1-x.webp", in: partial, made: late)
        try write("cover", "A ~1-x.jpg", in: partial, made: late)
        try write("source", "Album/B ~1-y.m4a", in: partial, made: early) // an album's own folder, MP3 from AAC
        try write("half", "Album/B ~1-y.mp3", in: partial, made: late)
        try write("video", "C ~1-z.f137.mp4", in: partial, made: early) // two parts that will be merged
        try write("audio", "C ~1-z.f140.m4a", in: partial, made: late)
        try write("alone", "D ~1-w.mp3", in: partial)
        Placement.removeUnfinishedConversions(in: partial, outputs: ["mp3"])
        #expect(names(partial) == ["A ~1-x.jpg", "A ~1-x.webm", "A ~1-x.webp", "Album", "Album/B ~1-y.m4a", "C ~1-z.f137.mp4", "C ~1-z.f140.m4a", "D ~1-w.mp3"])
        // A disk that doesn't tell which one is older: the preset does.
        let same = try temporaryFolder()
        try write("source", "A.opus", in: same, made: early)
        try write("half", "A.flac", in: same, made: early)
        Placement.removeUnfinishedConversions(in: same, outputs: ["flac"])
        #expect(names(same) == ["A.opus"])
    }

    /// Proven with the real yt-dlp: a paused MP3 was delivered with 164 of 1800 seconds.
    @Test func aPausedConversionIsNotDelivered() async throws {
        let folder = try temporaryFolder(), paths = try freshPaths()
        let fake = try FakeYtDlp(Self.parse + """
        trap 'echo "ERROR: Interrupted by user" >&2; exit 1' INT
        item "$id"
        if [ -e "$(part "$id").mp3" ]; then mv "$(part "$id").mp3" "$(file "$id").mp3"; done_ "$id" "$(file "$id").mp3"; exit 0; fi
        printf source > "$(part "$id").webm"
        if [ ! -e "$dir/second" ]; then touch "$dir/second"; sleep 0.05; printf half > "$(part "$id").mp3"; sleep 30 & wait $!; fi
        printf whole > "$(file "$id").mp3"; rm "$(part "$id").webm"
        done_ "$id" "$(file "$id").mp3"
        exit 0
        """)
        let engine = engine(fake, paths)
        let id = await engine.enqueue(try request(folder, format: .mp3), title: "Song")
        for _ in 0..<100 where !names(paths.partialFolder(forJob: id)).contains(where: { $0.hasSuffix(".mp3") }) { try await Task.sleep(for: .milliseconds(30)) }
        await engine.pause(id)
        _ = try await waitUntil(engine, id) { $0.state == .paused }
        await engine.resume(id)
        let job = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(job.state == .done && job.finished.first.map { text(URL(filePath: $0.filepath)) } == "whole")
    }

    // MARK: 2 and 3 replacing

    @Test func theFilesPresentOwnerDecides() throws {
        let path = "/Music/Intro.m4a", folder = URL(filePath: "/Music", directoryHint: .isDirectory)
        func done(_ id: String, at time: TimeInterval, format: OutputFormat = .m4a) throws -> DownloadJob {
            var job = DownloadJob(request: try request(folder, id, format: format), title: "Intro")
            job.state = .done
            job.finished = [FinishedItem(id: id, title: "Intro", filepath: path, isReencode: false, finishedAt: Date(timeIntervalSince1970: time))]
            return job
        }
        func offered(_ request: JobRequest, _ id: String, _ jobs: [DownloadJob], from: [String] = []) -> String? {
            NameCheck.sameDownload(request, predicted: path, itemID: id, page: nil, jobs: jobs, files: FileLookup(exists: { $0 == path }, whereFrom: { _ in from }))
        }
        let a = try done("aaaaaaaaaaa", at: 1), b = try done("bbbbbbbbbbb", at: 2)
        #expect(offered(a.request, "aaaaaaaaaaa", [a, b]) == nil && offered(a.request, "aaaaaaaaaaa", [b, a]) == nil)
        #expect(offered(b.request, "bbbbbbbbbbb", [a, b]) == path)
        // "Where from" of something else that was put there.
        #expect(offered(b.request, "bbbbbbbbbbb", [b], from: ["https://www.youtube.com/watch?v=ccccccccccc"]) == nil)
        #expect(offered(b.request, "bbbbbbbbbbb", [b], from: [b.request.url.absoluteString]) == path)
        // AAC and ALAC are both .m4a.
        #expect(offered(a.request, "aaaaaaaaaaa", [try done("aaaaaaaaaaa", at: 3, format: .lossless)]) == nil)
        #expect(offered(a.request, "aaaaaaaaaaa", []) == nil) // not in the Library
    }

    @Test func onlyTheFileThatWasAskedAboutIsReplaced() async throws {
        let folder = try temporaryFolder(), paths = try freshPaths()
        let song = folder.appending(path: "Song.m4a")
        try write("old", "Song.m4a", in: folder)
        let fake = try FakeYtDlp(Self.parse + """
        item "$id"
        if [ "$id" = rrrrrrrrrrr ]; then while [ ! -e "$dir/go" ]; do sleep 0.05; done; fi
        printf "song $id" > "$(file "$id").m4a"
        done_ "$id" "$(file "$id").m4a"
        exit 0
        """)
        let engine = engine(fake, paths)
        var again = try request(folder, "rrrrrrrrrrr")
        again.fileName = "Song"
        again.replace(song.path, with: "rrrrrrrrrrr")
        let r = await engine.enqueue(again, title: "R")
        _ = try await waitUntil(engine, r) { $0.currentTitle != nil }
        // Meanwhile the user keeps the old one under another name, and another song takes the free name.
        try FileManager.default.moveItem(at: song, to: folder.appending(path: "Song (kept).m4a"))
        _ = await engine.waitForCompletion(of: await engine.enqueue(try request(folder, "bbbbbbbbbbb"), title: "B"))
        #expect(text(song) == "song bbbbbbbbbbb")
        FileManager.default.createFile(atPath: fake.folder.appending(path: "go").path, contents: nil)
        _ = try await waitUntil(engine, r) { $0.state == .done }
        #expect(text(song) == "song bbbbbbbbbbb" && text(folder.appending(path: "Song (kept).m4a")) == "old")
        #expect(text(folder.appending(path: "Song [rrrrrrrrrrr].m4a")) == "song rrrrrrrrrrr")
    }

    @Test func aChangedFileIsKeptAndReplacingHappensOnce() async throws {
        let folder = try temporaryFolder(), paths = try freshPaths()
        let song = folder.appending(path: "Song.m4a")
        let fake = try FakeYtDlp(Self.parse + """
        for item in "$id" another0000; do item $item; printf "new $item" > "$(file $item).m4a"; done_ $item "$(file $item).m4a"; done
        exit 0
        """)
        let engine = engine(fake, paths)
        var again = try request(folder)
        try write("old", "Song.m4a", in: folder)
        again.replace(song.path, with: "abcdefghijk")
        try write("old, with the user's new tags", "Song.m4a", in: folder)
        _ = await engine.waitForCompletion(of: await engine.enqueue(again, title: "Song"))
        #expect(text(song) == "old, with the user's new tags")
        // As it was asked about: replaced, by its own item only, and the job forgets about it.
        again.replace(song.path, with: "abcdefghijk")
        let job = try #require(await engine.waitForCompletion(of: await engine.enqueue(again, title: "Song")))
        #expect(text(song) == "new abcdefghijk" && job.request.replaces == nil)
        // A job saved by an older version has no stamp: nothing is replaced.
        var old = try request(folder)
        old.replaces = song.path
        _ = await engine.waitForCompletion(of: await engine.enqueue(old, title: "Song"))
        #expect(text(song) == "new abcdefghijk")
        #expect(try request(folder).moved(to: folder).replaces == nil)
    }

    // MARK: 4 the user's own -o

    @Test(arguments: [
        (["-o", "Mine %(title)s.%(ext)s"], "Mine %(title)s"), (["-oMine.%(ext)s"], "Mine"), (["--output=default:Mine.%(ext)s"], "Mine"),
        (["--output", "Artist/Mine.%(ext)s"], "Artist/Mine"), (["-o", "chapter:%(section_title)s.%(ext)s"], "App"), (["-o", "no extension"], "App"), ([], "App"),
    ])
    func anOwnTemplateDoesNotSwitchTheProtectionOff(extra: [String], expected: String) throws {
        let id = try #require(UUID(uuidString: "1A2B3C4D-0000-0000-0000-000000000000"))
        let arguments = Placement.working(["-o", "App.%(ext)s", "-x"] + extra + ["--", "https://x.test"], job: id)
        #expect(Array(arguments.suffix(4)) == ["-o", expected + " ~1A2B3C4D-%(id.-32:)s.%(ext)s", "--", "https://x.test"])
    }

    // MARK: 5 the list of downloads

    @Test func anUnreadableListIsNeverOverwritten() async throws {
        let folder = try temporaryFolder(), file = folder.appending(path: "jobs.json")
        let jobs = try (0..<3).map { DownloadJob(request: try request(folder, "aaaaaaaaaa\($0)"), title: "\($0)") }
        try JobStore.write(jobs, to: file)
        #expect(await JobStore(file: file).load().jobs.count == 3) // makes the backup, too
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        let store = JobStore(file: file)
        let loaded = await store.load()
        #expect(loaded.jobs.count == 3 && !loaded.isLocked)
        let damaged = try #require(loaded.damagedFile)
        try JobStore.write([], to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: damaged.path)
        #expect(await JobStore(file: damaged).load().jobs.count == 3) // what couldn't be read is still there
        // Lost altogether: the last good list. Nothing there at all: a first launch.
        try FileManager.default.removeItem(at: file)
        #expect(await store.load().jobs.count == 3)
        try FileManager.default.removeItem(at: store.backup)
        let fresh = await store.load()
        #expect(fresh.jobs.isEmpty && fresh.damagedFile == nil)
        // Can't even be set aside: hands off.
        try JobStore.write(jobs, to: file)
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.path)
        #expect(await store.load().isLocked)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
    }

    // MARK: 6, 7 and 8 copies that were cut off, long IDs

    @Test(arguments: ["pause", "cancel", "remove", "another folder"])
    func halfACopyNeverStaysInTheFolder(how: String) async throws {
        let folder = try temporaryFolder(), other = try temporaryFolder(), paths = try freshPaths()
        let fake = try FakeYtDlp(Self.parse + """
        trap 'echo "ERROR: Interrupted by user" >&2; exit 1' INT
        case "$dest" in "\(other.path)"*) exit 0;; esac
        item "$id"
        printf whole > "$(part "$id").m4a"; printf wh > "$(file "$id").m4a"
        case "\(how)" in "another folder") echo "ERROR: unable to write data: [Errno 28] No space left on device" >&2; exit 1;; esac
        sleep 30 & wait $!
        """)
        let engine = engine(fake, paths)
        let id = await engine.enqueue(try request(folder), title: "Song")
        for _ in 0..<100 where !names(folder).contains(where: { $0.hasSuffix(".m4a") }) { try await Task.sleep(for: .milliseconds(30)) }
        switch how {
        case "pause":
            await engine.pause(id)
            _ = try await waitUntil(engine, id) { $0.state == .paused }
            #expect(names(paths.partialFolder(forJob: id)).contains { $0.hasSuffix(".m4a") }) // the whole one stays
        case "cancel":
            await engine.cancel(id)
            _ = try await waitUntil(engine, id) { $0.state == .cancelled }
        case "remove":
            await engine.remove(id)
            _ = try await waitUntilRemoved(engine, id)
        default:
            _ = try await waitUntil(engine, id) { $0.state == .failed }
            await engine.retry(id, in: other)
            _ = try await waitUntil(engine, id) { $0.state.isFinished }
        }
        #expect(names(folder).isEmpty)
    }

    /// A job that a crash left behind is tidied up when it is cancelled, too.
    @Test func halfACopyOfACrashedRunIsRemovedWithTheJob() async throws {
        let folder = try temporaryFolder(), paths = try freshPaths()
        var job = DownloadJob(request: try request(folder), title: "Song")
        job.state = .downloading
        let name = "Song\(Placement.marker(for: job.id))-abcdefghijk.m4a"
        try write("wh", name, in: folder)
        try write("whole", name, in: paths.partialFolder(forJob: job.id))
        try write("mine", "Song.m4a", in: folder)
        let engine = engine(try FakeYtDlp("exit 0"), paths)
        await engine.restore([job])
        await engine.cancel(job.id)
        #expect(names(folder) == ["Song.m4a"])
    }

    @Test func aCutOffCopyIsNotTakenForAnotherItem() throws {
        let folder = try temporaryFolder()
        let marker = Placement.marker(for: UUID())
        let start = "a_dj_with_a_long_name_and_show_"
        try write("x", "Show 11\(marker)-\(String((start + "11").suffix(32))).m4a", in: folder)
        func found(_ ids: Set<String>) -> [String] { Placement.leftovers(in: folder.path, marker: marker, ids: ids, nested: false).map(\.id) }
        #expect(found([start + "10"]).isEmpty)
        #expect(found([start + "10", start + "11"]) == [start + "11"])
        #expect(found([start + "11", start + "1-1"]).isEmpty) // looks the same in a file name
        // Files of one archive.org item begin alike: the end of the ID tells them apart.
        #expect(Placement.itemPart == "-%(id.-32:)s")
    }
}
