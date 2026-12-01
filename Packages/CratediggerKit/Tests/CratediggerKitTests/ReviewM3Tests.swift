import Foundation
import Testing
@testable import CratediggerKit

// Regression tests for the M3 review (2026-11-23), one per finding.

extension DownloadEngineTests {
    /// Finding 1: removing a running job released neither its slot nor its partial files.
    @Test func removingARunningJobFreesItsSlotAndFiles() async throws {
        let fake = try FakeYtDlp("""
        if [ -f "$dir/long-done" ]; then
        \(FakeYtDlp.done("b", "b.m4a"))
          exit 0
        fi
        touch "$dir/long-done"
        trap 'exit 1' INT
        echo 'YTDLP_ITEM {"id": "a", "title": "A"}'
        sleep 30 & wait $!
        """)
        let (engine, paths) = try fake.engine(parallel: 1)
        let first = await engine.enqueue(singleRequest(paths), title: "A")
        _ = try await waitUntil(engine, first) { $0.currentIndex == 1 }
        let partial = paths.partialFolder(forJob: first)
        try Data("half".utf8).write(to: partial.appending(path: "a.m4a.part"))
        await engine.remove(first)
        let second = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/watch?v=bbbbbbbbbbb"), title: "B")
        #expect(try await waitUntil(engine, second) { $0.state.isFinished }.state == .done)
        #expect(await engine.job(first) == nil)
        #expect(!FileManager.default.fileExists(atPath: partial.path))
    }

    /// Finding 3: a network error followed by a missing format still gets the relaxed retry.
    @Test func retriesAreDecidedFromTheCurrentRunOnly() async throws {
        let fake = try FakeYtDlp("""
        echo run >> "$dir/runs"
        runs=$(wc -l < "$dir/runs" | tr -d ' ')
        if [ "$runs" = 1 ]; then echo 'ERROR: [youtube] abcdefghijk: Unable to download API page: The read operation timed out' >&2; exit 1; fi
        if [ "$runs" = 2 ]; then echo 'ERROR: [youtube] abcdefghijk: Requested format is not available' >&2; exit 1; fi
        \(FakeYtDlp.done("abc", "song.m4a"))
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        _ = try await waitUntil(engine, id) { $0.retryCounts?["network"] == 1 }
        await engine.resume(id) // skip the 15 s network wait
        let job = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(job.state == .done)
        #expect(job.relaxedFormat == true)
        #expect(job.retryCounts == ["network": 1, "formatUnavailable": 1])
        #expect(job.diagnosis == nil)
    }

    /// Findings 6 and 10: every run rebuilds its command; "stop after 3" counts what is left.
    @Test func rerunsRebuildTheCommandAndCountWhatIsLeft() async throws {
        let fake = try FakeYtDlp("""
        printf '%s\\n' "$@" > "$dir/args"
        if [ ! -f "$dir/tried" ]; then
          touch "$dir/tried"
        \(FakeYtDlp.done("a", "a.m4a"))
          echo 'ERROR: [youtube] bbbbbbbbbbb: Unable to download webpage: The read operation timed out' >&2
          exit 1
        fi
        exit 0
        """)
        let (engine, paths) = try fake.engine()
        var request = singleRequest(paths, url: "https://www.youtube.com/@x/videos", kind: .channel, items: 243)
        request.options.filters.maxDownloads = 3
        let id = await engine.enqueue(request, title: "X")
        _ = try await waitUntil(engine, id) { $0.retryCounts?["network"] == 1 }
        await engine.resume(id)
        _ = try await waitUntil(engine, id) { $0.state.isFinished }
        let args = try String(contentsOf: fake.folder.appending(path: "args"), encoding: .utf8).split(separator: "\n").map(String.init)
        let index = try #require(args.firstIndex(of: "--max-downloads"))
        #expect(args[index + 1] == "2")
        #expect(args.first == "--ignore-config")
    }

    /// Finding 7: an empty list with exit 0 is not a success.
    @Test func anEmptyListIsAFailure() async throws {
        let fake = try FakeYtDlp("exit 0\n")
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/@x/videos", kind: .channel, items: nil), title: "X")
        let job = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(job.state == .failed)
        #expect(job.diagnosis?.message == "Nothing to download: this list is empty.")
    }

    /// Findings 8 and 9: a playlist run whose only errors are skips is done, and a skip
    /// met again after a retry is counted once.
    @Test func skipsAloneFinishAPlaylistAndCountOnce() async throws {
        let fake = try FakeYtDlp("""
        echo "ERROR: [youtube] aaaaaaaaaaa: Private video. Sign in if you've been granted access to this video" >&2
        if [ ! -f "$dir/tried" ]; then
          touch "$dir/tried"
          echo 'ERROR: [youtube] bbbbbbbbbbb: Unable to download webpage: The read operation timed out' >&2
        fi
        echo 'YTDLP_LIST {"id": "PLx"}'
        exit 1
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths, url: "https://www.youtube.com/playlist?list=PLx", kind: .playlist, items: 2), title: "List")
        _ = try await waitUntil(engine, id) { $0.retryCounts?["network"] == 1 }
        await engine.resume(id)
        let job = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(job.state == .done)
        #expect(job.skipped == 1)
    }

    /// Minor: yt-dlp's own usage errors ("no such option") show up as the reason.
    @Test func usageErrorsExplainTheFailure() async throws {
        let fake = try FakeYtDlp("""
        echo 'Usage: yt-dlp [OPTIONS] URL [URL...]' >&2
        echo 'yt-dlp: error: no such option: --frobnicate' >&2
        exit 2
        """)
        let (engine, paths) = try fake.engine()
        let id = await engine.enqueue(singleRequest(paths), title: "Song")
        let job = try await waitUntil(engine, id) { $0.state.isFinished }
        #expect(job.state == .failed)
        #expect(job.diagnosis?.message == "no such option: --frobnicate")
    }
}

extension ProbeServiceTests {
    /// Findings 2 and 4: probes ignore the user's yt-dlp config and use cookies and proxy.
    @Test func probesIgnoreUserConfigAndUseCookiesAndProxy() {
        var network = NetworkOptions()
        network.cookies = .browser("firefox")
        network.proxy = "socks5://127.0.0.1:1080"
        let tools = ToolPaths.inFolder("/T")
        let probe = ProbeService.arguments(for: URL(string: "https://www.youtube.com/watch?v=BHcfpV8vUZU")!, kind: .single,
                                           selection: [], tools: tools, network: network)
        #expect(probe.first == "--ignore-config")
        #expect(probe.contains("--cookies-from-browser") && probe.contains("firefox"))
        #expect(probe.contains("socks5://127.0.0.1:1080"))
        #expect(probe.suffix(2) == ["--", "https://www.youtube.com/watch?v=BHcfpV8vUZU"])
        let check = SubscriptionCheck.arguments(for: URL(string: "https://www.youtube.com/@x/videos")!, archive: "/a", tools: tools, network: network)
        #expect(check.first == "--ignore-config" && check.contains("--cookies-from-browser"))
    }

    /// Finding 7: an empty list is reported at the probe, before anything is queued.
    @Test func emptyListProbeIsAnError() async throws {
        let fake = try FakeYtDlp("""
        case "$*" in *--lazy-playlist*) exit 0;; esac
        echo '{"_type": "playlist", "id": "UCx", "title": "Some Artist - Topic - Videos", "entries": []}'
        """)
        let service = ProbeService(tools: fake.tools)
        do {
            _ = try await service.probe(URL(string: "https://www.youtube.com/@x")!, kind: .channel)
            Issue.record("expected an error")
        } catch let ProbeError.failed(diagnosis?) {
            #expect(diagnosis.message == "Nothing to download: this list is empty.")
        }
    }
}

extension ToolManagerTests {
    /// Finding 5: a complete download from an interrupted install is reused, not
    /// re-requested (the server answers that with HTTP 416).
    @Test func completeStagedDownloadIsReused() async throws {
        let paths = try freshPaths()
        var server = try FakeToolServer()
        let asset = URL(string: "https://github.com/denoland/deno/releases/download/v2.9.8/deno-aarch64-apple-darwin.zip")!
        let zip = try #require(server.client.files[asset])
        let staging = paths.tools.appending(path: ".staging/deno")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: zip, to: staging.appending(path: "deno-aarch64-apple-darwin.zip"))
        try asset.absoluteString.write(to: staging.appending(path: "source.txt"), atomically: true, encoding: .utf8)
        server.client.files[asset] = nil // any download attempt would now fail
        let versions = try await ToolManager(paths: paths, client: server.client).install([.deno])
        #expect(versions == [.deno: "2.9.8"])
    }
}

@Suite("LogLine")
struct LogLineTests {
    @Test func usageErrorsAreErrors() {
        let line = LogLine("yt-dlp: error: no such option: --frobnicate")
        #expect(line.level == .error && line.message == "no such option: --frobnicate")
        #expect(ErrorInterpreter.diagnose(line: line.text)?.kind == .other)
    }
}
