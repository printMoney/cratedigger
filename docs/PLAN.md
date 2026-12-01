# Cratedigger — build plan

Source of truth for scope: `SPEC.md` (brief 2026-11-22). This file tracks progress.
Legend: `[ ]` todo · `[x]` done (with evidence) · `[~]` partly done / deviates (see note).

## Environment (Phase 0, 2026-11-22)

| Check | Result |
|---|---|
| macOS / CPU | 27.2.1 (26B131), arm64 |
| Xcode | 27.2 (27B52), full Xcode selected; SDK macOS 27.2; Swift 6.4.2 |
| Project tooling | Xcode ships `xcodeproj` + `xcprojformatter` → JSON project format (SPEC §4 option 1) |
| Homebrew / gh | 7.0.15 / 2.105.0, logged in as `printMoney` (scopes repo, workflow); repo name `cratedigger` free |
| Dev tools (Homebrew) | yt-dlp 2026.10.26, FFmpeg/FFprobe 9.0.2, Deno 2.9.8, XcodeGen 2.47 (fallback) |
| Screen capture | works (Screen Recording already granted) |
| git identity | not set → asked the user |
| Bundle ID | `io.github.printmoney.cratedigger` |
| Tool downloads (sizes from HTTP) | yt-dlp_macos 35 MB, yt-dlp_macos.zip 51 MB, ffmpeg.zip 27 MB, ffprobe.zip 27 MB, Deno 36 MB. Note: martin-riedl.de sometimes answers `HEAD` with 404 → use `GET` for sizes. |

## Decisions log

| Topic | Decision | Why |
|---|---|---|
| Project file | JSON `Cratedigger.xcodeproj/project.xcproj` created with Xcode's `xcodeproj` CLI, synchronized `App/` folder | SPEC §4 option 1; verified in M0 |
| Persistence | Codable JSON (`jobs.json` via `JobStore`), not SwiftData (decided in M3) | jobs are Sendable value types that cross actors anyway; no migration framework; easy to test |
| Settings | `AppSettings` in UserDefaults (download options as JSON); a `revision` counter makes the engine and probe pick up changes at once | simple, testable by hand, survives app updates |
| Job logs | one file per job in `Logs/` (`<title> (<id>).log`, last 500 lines), written after every run, deleted with the job | Settings ▸ Advanced ▸ Open Logs Folder; logs survive a relaunch |
| Hotkey | Carbon `RegisterEventHotKey` with an own recorder field; default ⌃⌥⌘D where macOS uses ⌥⌘D itself (M5) | no dependency, no Accessibility permission; SPEC's default never reaches an app on a standard Mac |
| Screenshots | DEBUG-only `--demo-*` launch arguments (`App/System/DemoOptions.swift`) put the UI in a fixed state; `scripts/screenshots.sh` captures only our windows with `screencapture -l <windowID>` | deterministic, no Accessibility permission, never captures the user's other windows |
| Test isolation | All base folders (tools, caches, app support) overridable with `CRATEDIGGER_HOME`; tests/smoke use `build/` inside the project | never touch or delete the user's real folders during tests |

## Milestones

### M0 Setup — proof: `scripts/build.sh` and `scripts/test.sh` green
- [x] Phase 0 environment check reported
- [x] git repo, `.gitignore`, local git identity (printMoney + GitHub no-reply email, this repo only)
- [x] `Cratedigger.xcodeproj` (JSON format) with synchronized `App/` folder; `xcodebuild -list` + build + opens in Xcode
- [x] `Packages/CratediggerKit` skeleton (library, `cdctl`, Swift Testing target) linked into the app
- [x] Custom `@main` with `--cover` CLI mode stub
- [x] `scripts/build.sh`, `test.sh`, `run.sh` (+ stubs for smoke, screenshots, release)
- [x] `CLAUDE.md`, `docs/PLAN.md`
- Evidence: `scripts/build.sh` → `app: 0 errors, 0 warnings` (Xcode result bundle count) + `cdctl: 0 errors, 0 warnings` + `BUILD OK (Release)`; `scripts/test.sh` → `TESTS OK (1 tests)`. App signed `adhoc,runtime` (hardened). `Cratedigger --cover …` exits 0 in 0.3 s without UI. Xcode 27.2 opened the project (Package Dependencies: CratediggerKit local; scheme Cratedigger › My Mac) and left `project.xcproj` unchanged.

### M1 Kit core — proof: ≥ 120 unit tests green, golden tests for every preset × kind
- [x] `LinkExtractor` (NSDataDetector, `.webloc`/`.url`, one-per-line, trailing punctuation)
- [x] `URLNormalizer` (scheme, tracking params, `/videos` default tab)
- [x] `URLClassifier` → `LinkKind` + site; table test with 70 URLs; music/video mode rules (`ModeRules`)
- [x] `Preset`, `DownloadOptions` (tolerant JSON decoding), `FilenameTemplates` (digit count N), `FolderNaming`, `MatchFilters`
- [x] `TemplatePreview`: yt-dlp template mini engine for the live filename preview (fields, `a,b`, `a+1-b`, `>%Y`, `&…|…`, width/precision/signs, `.NB`, sanitising) — expected strings produced by yt-dlp 2026.10.26 itself; also applies the tidy/artist-split rules to raw probed titles
- [x] `ArgumentBuilder` (pure): Appendix B exact; invariants for every preset × kind (42 combos); 16 behaviour tests; `relaxingFormat` for the "format not available" retry
- [x] Golden files `Tests/…/Fixtures/Golden/<preset>.json` (6 presets × 7 kinds, exact arrays, reviewed by hand) + spot-check test; re-record with `CRATEDIGGER_RECORD=1 scripts/test.sh --filter Golden`
- [x] `ShellQuote` (Copy command, shell-style split of extra args)
- [x] `LineProtocolParser` (ITEM / PROGRESS / PP / DONE, missing keys, floats/strings/null/NaN, malformed → log) + `QualityVerdict` badge from `YTDLP_DONE` (no re-encode / converted / no further loss) + `JobLog` (last 500 lines)
- [x] `ErrorInterpreter`: every §13 row has samples (`Fixtures/stderr-samples.txt`, 37 lines: real captures + wording from yt-dlp's source); priority order (root causes before symptoms; warnings count for JS runtime, tools, bot check, rate limit, outdated)
- [x] `CoverProcessor` + `CoverCLI` (app `--cover` and `cdctl cover`/`--cover`): generated fixtures pillarbox, letterbox, both, blurred background, full-bleed, square, tiny 120×90, 4:3 hqdefault (+ wide hqdefault, plain cover with logo); always exits 0
- Evidence (2026-11-22): `scripts/test.sh` → `TESTS OK (135 tests)` in 19 suites (121 at the M1 commit, +14 regression tests from the review); `scripts/build.sh` → `BUILD OK (Release)`, app and cdctl 0 errors / 0 warnings.
- Adversarial review of the M1 diff (subagent, SPEC §0.5): 12 findings, all checked against the code and yt-dlp 2026.10.26's source, all fixed with regression tests (`ReviewFixTests.swift`):
  1. "This video" links with `&list=` (incl. Mixes) would download the whole list → single jobs get `--no-playlist`.
  2. Quality badge used the source *video* codec for music made from muxed files → music jobs judge audio only; `ArgumentBuilder.effectiveFormat` exposes the M4A→ALAC switch.
  3. Search jobs would page through endless results → `ytsearchN:<query>` (N = item count, default 20, max 100), form-encoded `+` decoded; golden search case is now a real search.
  4. Trailing `_` (valid in IDs/handles) was stripped → only stripped as Markdown emphasis.
  5. YouTube channels without a Videos tab ("Topic" channels) fail with the forced `/videos` (SPEC §6 rule) → new error row "No Videos tab" + `URLNormalizer.channelURLWithoutTab` for M3's retry (bare URL: yt-dlp switches Topic channels to their uploads playlist; `/videos` stays the default because the bare URL nests Videos/Shorts/Live and breaks numbering). `music.youtube.com/channel/UC…` → `www.youtube.com/channel/UC…/releases` (yt-dlp would otherwise take the uploads).
  6. `soundcloud.com/<artist>` includes reposts in yt-dlp → normalised to `/<artist>/tracks`; archive.org items can be albums → kind `.unknown` until the probe decides (M3).
  7. Job-level error choice: skipped items (private, premiere) no longer hide the real failure; weak warnings (rate limit, bot check) only explain symptoms, strong ones (JS runtime, tools, outdated) also explain unknown errors.
  8. Words like "cover.jpg", "St.Vincent" became links → the word pass only accepts schemes, `www.` and known media sites (macOS's detector already handles real domains).
  9. Custom template + subscription number gave "NA - …" → the literal number replaces the template's numbering fields (or prefixes it).
  10. Curated playlists kept each track's own album → album = playlist title, album artist = playlist uploader (albums/releases keep the track's album first).
  11. Filename preview could crash or allocate gigabytes on odd input → no trapping conversions, width/precision capped at 255.
  12. Probe selector for MP4 didn't match the download → `ArgumentBuilder.selectionArguments` (same `-f`/`-S`/merge format as the download) for M3's probe.
- Evidence, real runs without network (yt-dlp 2026.10.26, local files via `--enable-file-urls`): (1) the full golden M4A single recipe with `cdctl` (path with a space) as cover hook turned a 1280×720 pillarboxed thumbnail into an embedded 720×720 `attached_pic`; tags title "Noche de Luna (1974)", artist "Grupo Raro", date 1974, comment = source URL; file "Grupo Raro - Noche de Luna (1974).m4a"; badge "No re-encode · AAC 128 kbps" (output saved in `Fixtures/Logs/local-hook-m4a.*`). (2) The Release app `Cratedigger --cover --mode auto` squared a pillarboxed JPG, left a 16:9 test pattern alone, logged a missing file and exited 0 (0.5 s).
- Decisions made in M1:
  - Artist-release jobs (Releases/Playlists tabs, Bandcamp discography) put each album in a sub-folder via `%(playlist_title)s/` in `-o` (the only folder part allowed); non-YouTube channels use `%(channel,uploader)s` for album tags (SoundCloud has no `channel`); folder names replace `/ : $ \` with look-alikes (yt-dlp expands `$VARS` in `-P` paths).
  - Single-file template is `%(artist,uploader&{} - |)s%(title).150B.%(ext)s` instead of SPEC's `%(artist,uploader)s - …`: same result when an artist or uploader exists, but no "NA - Title" when a site has neither (verified with yt-dlp).
  - With `--print`, yt-dlp sends ITEM/PROGRESS/DONE to stdout and PP/warnings/errors to stderr (verified): the parser reads both pipes alike.
  - Archive skips print nothing in quiet mode (verified) → M3 must count "skipped (in archive)" as probe entries minus items seen.
  - Error table additions (ground truth): "This content isn't available, try again later" and "rate-limited by YouTube" → rate limit; "captcha challenge" → bot check; offline/DNS/timeout → new "No connection" row; tool paths with "Permission denied" → tools, not folder.
  - Relaxed retry appends `/b`, or `/ba*/b*` when the selector already ends in `/b` (all our selectors do).
  - Cover safety: square images are never trimmed; a trim that would lose more than half of the short side is ignored (plain covers with a small logo); bars must be flat (±12) and within 24 of the edge colour, so smooth blurred backgrounds aren't trimmed; the centred-square search also runs on the untrimmed picture and snaps to the strongest edge columns; EXIF-rotated images are left alone.
  - `cdctl` accepts `--cover` so it can stand in for the app as yt-dlp's cover hook in smoke runs.
  - The AV1 `-S` sort may prefer VP9 when a video has no AV1 — check with a real run in M3 before relying on it.
- For M3 (from the review): probe with `selectionArguments`; badge with `effectiveFormat`; on "No Videos tab" retry once with `channelURLWithoutTab`; refine `.unknown` (archive.org, generic pages) from the probe's entry count; count archive skips as probe entries minus items seen.

### M2 Tools — proof: fresh tools folder → all three installed; versions print from the app and `cdctl`
- [x] `ToolManifest` (`tools/manifest.json`: version, SHA-256, source, size, install date, channel, last check; tolerant decoding) + `ToolManager` actor: install, SHA-256 verify, unpack with `ditto`, test-run from staging, swap in (old copy restored on failure), update check once a day, stable/nightly, Homebrew option (`ToolLocation`)
- [x] `ToolSources`: latest versions from redirects (GitHub `/releases/latest`, martin-riedl `redirect/latest`) — no GitHub API, no rate limit; checksums from `SHA2-256SUMS`, `<asset>.sha256`, `<asset>.sha256sum`
- [x] `URLSessionHTTPClient`: resumable downloads (Range + 206, retries), sizes from HTTP headers via a 1-byte range request (HEAD is unreliable on martin-riedl.de), redirects read with GET without following
- [x] Recovery: program killed by macOS → clear quarantine, ad-hoc `codesign`, retry (tested with a real unsigned binary)
- [x] Measure yt-dlp one-file vs zip start-up, keep the faster (verify) → zip build, 24× faster start (see verify table)
- [x] `cdctl tools install|versions|updates|sizes`
- [x] Onboarding sheet (one Install button, per-tool size → progress → checkmark, "Use Homebrew Tools" when available) and Settings ▸ Tools (versions, Use, yt-dlp releases, Update automatically, Check for Updates, Reinstall, Show in Finder); daily auto-update at launch
- Evidence (2026-11-22): `scripts/test.sh` → `TESTS OK (148 tests)` in 22 suites (13 new: sources, manifest, install with a fake server, bad checksum keeps the working version, broken program not installed, once-a-day updates, process timeouts, signature repair); `scripts/build.sh` → `BUILD OK (Release)`, 0 warnings.
- Evidence, real network: `CRATEDIGGER_HOME=build/fresh-home cdctl tools install` on an empty folder installed yt-dlp 2026.10.26 (54.2 MB), FFmpeg 9.1 (28.6 MB), FFprobe 9.1 (28.5 MB), Deno 2.9.8 (38.8 MB) in 16 s, all SHA-256 verified; `cdctl tools versions` → all four "ok". The installed yt-dlp + FFmpeg ran the golden M4A recipe offline: 720×720 cover, tags, no warnings.
- Evidence, app (screenshots in `build/shots/`, not committed): Debug app with an empty `CRATEDIGGER_HOME` showed the onboarding with versions and sizes (150.1 MB); with `--demo-auto-install` it installed everything itself (in-progress and "All set." states captured); Settings ▸ Tools and the main window show all four versions with green checks; "Last checked" proves the launch-time update check.
- Decisions: tools layout `tools/yt-dlp/yt-dlp_macos` (+ `_internal/`), `tools/ffmpeg`, `tools/ffprobe`, `tools/deno` (`ToolPaths.managed`); DEBUG launch flags `--demo-auto-install`, `--demo-open-settings`; screenshots are taken by running the app binary directly with `CRATEDIGGER_HOME` and capturing only our windows (`build/bin/winid` + `screencapture -l`).
- Adversarial review of the M2 diff (subagent, frozen copy): 9 findings, all fixed with regression tests: (1) a download cancelled before it started could hang forever → `FileWriter` keeps an early completion, cancellation checked per download and per tool, launch work runs in a model-owned task; (2) one failing lookup hid every update → per-tool lookups with per-tool failures; (3) the check was stamped before installing, so a failed update waited 24 h and Settings hid the error → stamped only when nothing is left, errors shown in Settings; (4) replacing yt-dlp's folder killed running downloads (PyInstaller onedir) → one folder per version behind a `tools/yt-dlp` symlink, jobs start from the resolved path, old versions removed at launch; (5) no check at all with auto-update off → daily check always, "Install Updates" button; (6) repair re-signed crashed/slow programs → only SIGKILL without timeout; (7) a future check date blocked updates → stale; (8) one bad manifest entry dropped all → per-entry decoding; (9) weak retries → 5xx/429 retried, partial downloads kept for the next try, "Try Again" installs only what is missing.

### M3 Engine — proof: smoke scenarios 1–6 pass via `cdctl`
- [x] `JobRunner` (Process with argv, one pipe for stdout+stderr so lines keep their real order, own readability-handler reader per job, PATH with the tools first, SIGINT pause/cancel via `ProcessHandle`, 2 s drain after exit)
- [x] `DownloadEngine` actor (parallel limit 1–6, queue, pause/resume/cancel/retry/remove, automatic retries: relaxed format, Topic channel → bare URL, rate limit → 30 min + Gentle, network → backoff; events ≤ 10 Hz; `--limit-rate` via settings; `-N 4` video from the builder; restore after relaunch maps running → paused)
- [x] `ProbeService` (single `-J --no-playlist` with `selectionArguments`; `--flat-playlist -J`; streamed `scan`; 10-minute cache), `JobPlanner` (folder, kind refinement, lossless switch), `SubscriptionCheck` (`--break-on-existing`)
- [x] Quality badge from the probe (`QualityVerdict.predict`) and from `YTDLP_DONE` (with `effectiveFormat`)
- [~] Store → moved to M4 with the queue/Library UI (decision below); `DownloadJob` is already `Codable` and `restore(_:)` exists
- [x] Where-from xattr, MP4 playability check, disk-space helpers (`DiskSpace`), keep-awake (`KeepAwake`), `MediaInfo` (ffprobe), `Capabilities.hardwareAV1`
- [x] `cdctl probe|args|download|cover|smoke` (+ `tools …` from M2)
- [x] `scripts/smoke.sh` scenarios 1–6 (+ 3b ALAC guard) → `SMOKE OK`
- Evidence (2026-11-22): `scripts/test.sh` → `TESTS OK (179 tests)` in 29 suites (2.4 s); `scripts/build.sh` → `BUILD OK (Release)`, 0 warnings; `scripts/smoke.sh` → `SMOKE OK`, 33 of 33 checks in 49 s (full output in `build/results/smoke.log`): M4A remux (AAC 130 kbps, no re-encode), Original Opus (no re-encode), MP3, ALAC (codec alac), each with a square cover, title/artist tags, comment = source URL and Where-from; channel archive (243 videos): files 243/242/241 with track tags 243/242/241, archive 3 lines, subscription re-check 0 new; MP4 H.264+AAC `isPlayable = true` on an AV1-capable Mac; nonsense URL → "Not found".
- Smoke findings (fixed, with tests): the AV1 sort ranked VP9 above H.264 → unplayable MP4 → AV1 > HEVC > H.264 without VP*; HTTP 404 had no friendly row → "Not found"; Balanced pace slept through a 5,686-video listing for 3 downloads → pace follows `min(items, max downloads)`; Opus/FLAC tags share one DESCRIPTION field so the description replaced the source URL → description left out there.
- Engine finding (fixed, with tests): reading output with `FileHandle.bytes` let one quiet job stall every other job's reader (a 12-line test took 30 s) → own `readabilityHandler` reader per job.
- SPEC's test channel `@discodelicdiscosviajantes6959` answers 404: the same channel ("Discodelic Discos Viajantes") is now `@discodelic_discos_viajantes`; smoke uses its channel ID URL (override: `SMOKE_CHANNEL_URL`).
- Decisions: persistence = Codable JSON files (queue + history) instead of SwiftData: jobs are value types that cross actors anyway, no migration framework needed, easy to test; revisit only if the Library outgrows it. `cdctl` is the cover hook in smoke runs. Probe and download each list a channel (≈ 1 min for 5,000+ videos); reusing the probe's JSON with `--load-info-json` is a possible M6 speed-up.
- Adversarial review of the M3 diff (subagent, frozen copy): 10 findings + 7 minor, fixed with regression tests (`ReviewM3Tests.swift`), smoke still `SMOKE OK` (33/33, 69 s):
  1. removing a job could leak its parallel slot and keep-awake, and never deleted `partial/<id>` → removal goes through `finish()`, partial files always deleted;
  2. yt-dlp read the user's own config (e.g. `-x --audio-format mp3` turned MP4 jobs into audio) → `--ignore-config` on every call (Appendix B + this flag; goldens re-recorded);
  3. retries and messages used the log of every earlier run (network then missing format never got the relaxed retry; "Interrupted by user" as the final message) → current run only, retry budget per error kind;
  4. probes, scans and subscription checks ignored cookies and proxy → `ProbeService(network:)`, `SubscriptionCheck(…network:)`;
  5. an interrupted tool install failed forever with HTTP 416 → a complete staged file is verified and reused; 416 restarts the download;
  6. "stop after N" restarted its count on every resume/retry → each run passes N minus what is done;
  7. "Topic" channels: the bare-URL fallback returns an empty list (exit 0) and "succeeded" with nothing → no fallback; empty lists fail clearly; the error now offers the Releases tab;
  8. a playlist run whose only errors were skips ended "failed" → done;
  9. skips and "already in the archive" were counted again on every run → per item ID, own downloads excluded;
  10. saved jobs kept their old command (stale cover-hook path after moving the app) → commands are rebuilt for every run.
  Minor: playability check only for MP4 (QuickTime never plays MKV), a pause/cancel arriving after success keeps "done", the process handle is marked finished in the termination handler, the line reader no longer closes a handle that may still be read, a listing that fails half-way is an error, a partly failed update check isn't recorded, yt-dlp usage errors ("no such option") become the message.

### M4 Main window — proof: screenshots reviewed against §14
- [x] Store: `JobStore` (queue + history in `jobs.json`, lossy per job, atomic; saved at most every 2 s and on quit) — jobs survived a relaunch (Library screenshot)
- [x] `NavigationSplitView`: Downloads (badge = active jobs), Library, Subscriptions (placeholder until M8); window min 900×600
- [x] Smart field: glass capsule (`glassEffect(.regular.interactive(), in: .capsule)`), Paste button, drag & drop (URLs, `.webloc`/`.url`), Return downloads, 300 ms debounce, real probe with the preset's own selection
- [x] Detection card (regular material): thumbnail (square for music and collections), title (tab suffix stripped), channel, kind chip with count, duration, size estimate, quality badge
- [x] Action cluster in `GlassEffectContainer`: Music/Video, preset, folder pill (NSOpenPanel), Options, Download (`.glassProminent`, Return)
- [x] Options sheet: numbering, cover, tags, MP3/lossless variants, video resolution/subtitles/chapters, SponsorBlock, filters (dates, durations, title words, stop after), item picker (Select All/None/Newest N), pace, extra arguments with the `--exec` warning, Copy Command
- [x] Queue: Active / Queued / Finished Today, thumbnail, status line ("Downloading 2 of 3 · 4.2 MB/s · 2 min left"), progress, status chip, hover pause/resume/retry/cancel/reveal, context menu (copy link/command, log, retry failed, open folder, remove), log sheet with Copy Log
- [x] Duplicate detection (`DuplicateCheck`: focus the queued job; "Downloaded on … Download again?") and low-disk-space warning
- [x] Library table: search, sort, open, reveal, copy link, Quick Look on Space, Download Again as another preset (from the file's own "Where from" link, not the whole channel), Remove from List (files stay), Move to Trash… with confirmation
- [x] Settings scene: Music (preset, folder, file names with live preview, numbering, cover, tags), Video (preset, folder, resolution cap, subtitles, chapters, SponsorBlock), Network (parallel jobs, pace, speed limit, proxy, cookies with the main-account warning), Tools (M2), Advanced (extra arguments, temporary files folder, keep partial files, open logs, reset). General comes with its features in M5; the Apple Music hand-off with Should item 5.
- [x] Screenshots in `docs/screenshots/` via `scripts/screenshots.sh`: main-empty, channel-detected, queue-running, library, settings, settings-network, settings-advanced
- Evidence (part 1, 2026-11-23): `scripts/test.sh` → `TESTS OK (183 tests)`; `scripts/build.sh` → 0 warnings. Debug app with a test home (`build/shots/m4-*.png`): empty window; channel detected (243 tracks, about 4.19 GB, M4A); real 3-track download from the window (badge 1, "3 of 243 · Processing cover…", then "3 files downloaded"; files 241–243 on disk); Library after relaunch.
- Fixed while looking at screenshots: cluster controls truncated ("D…", "Optio…", Download "…"), empty state shown under the card, "- Videos" titles, channel avatars cropped to 16:9, folder pill collapsing to an icon, "3 of 243" progress for a 3-item job (`targetCount`: list minus archive, picker, stop-after).
- Mode note: a plain YouTube channel has no music signal in SPEC §6's rules, so it starts as Video; switching once is remembered per site.
- DEBUG flags for screenshots: `--demo-paste`, `--demo-download`, `--demo-max`, `--demo-mode`, `--demo-tab`, `--demo-settings-tab` (plus M2's).
- Evidence (part 2, 2026-11-29): `scripts/test.sh` → `TESTS OK (200 tests)`; `scripts/build.sh` → Release 0 errors, 0 warnings; `scripts/smoke.sh` → `SMOKE OK` (33 checks, 72 s); all six screenshots reviewed against §14; two links pasted at once in the Debug app (test home) → two jobs, both songs downloaded "No re-encode", one log file each.
- Real-world break found by smoke (2026-11-29): YouTube's new player crashed yt-dlp 2026.10.26's challenge solver inside Deno ("a.addOnDisposeCallback is not a function"), so the M4A stream answered 403. yt-dlp 2026.11.23 fixes it. Changes: smoke now installs pending tool updates first, like the app does daily; the error interpreter says "yt-dlp needs an update" when the solver crashed in a working Deno (it used to say "Reinstall Deno", which wouldn't help).
- Part 2 also: settings reach new downloads, probes and the engine at once; job logs are saved after every run, shown again after a relaunch and deleted with the job (`JobFilesTests`); Cancel can keep partial files so Retry continues them; the temporary-files folder can be moved; Reset All Settings now also resets the presets and tool choices in the running app (before: only after a relaunch); the screenshot script stops only its own Debug build, never another Cratedigger; settings changes reach the engine even when only the Settings window is open (the app model observes them itself, not the main window's view).
- Fixed while looking at screenshots (part 2): code font on the "Own template" and "Extra yt-dlp arguments" labels, the folder pill shrinking to "Di…s" at the minimum width (the preset menu now gives way first), empty space below the Network and Advanced tabs.
- Known: some screenshots show the window inactive (grey traffic lights); the README shots in M7 need the active look.
- Tried by hand (2026-11-30, throwaway copy of the app that opens the real menus and clicks the real buttons in-process): Library context menu (Quick Look **crashed** on an unselected row → fixed; Download Again, Trash question + Cancel, Remove from List fine), item picker (None, All, single ticks, Newest N → planned id filter). Closing the main window quits the whole app until M5.
- Adversarial review of the M4 diff (subagent, frozen copy 965869c, many findings proven with experiments): 2 critical, 12 important, a list of smaller ones; fixed with regression tests (`ReviewM4Tests`, `SmartFieldTests`, Library and Intake tests; 248 tests):
  1. Download Again kept, re-encoded or silently replaced the existing file with a false badge → `NameCheck` (yt-dlp predicts the exact name offline from the probe's answer), `Redownload` (same name next to the old file; another preset gets " (ALAC)" …; a different video gets " [id]"), a replacement is swapped in only when complete; proven in the app with real downloads (M4A → again → ALAC → again → damaged file: right codecs, no leftovers);
  2. the job list could be wiped (quit before loading, unreadable jobs, damaged file) → saved only after loading, unreadable jobs written back unchanged, damaged file set aside, backup restored;
  3. Download Again on a moved file took the whole channel → own page, http(s) single pages only, never a list;
  4.–7. smart field (batch settings, lost links, discarded picks, stale results) → rewritten as `SmartField` in the Kit: one generation number per probe, choices carried across modes, questions once per batch, text only cleared when everything was added; cancelled probes stop their yt-dlp;
  8. picked albums on Releases/Playlists tabs downloaded nothing → two OR-ed match filters (verified on a real Releases tab); counts of lists of lists are honest;
  9. `yt-dlp_macos: error:` had no reason; typos in Settings broke every link → recognised; speed limit, proxy, template and cookies are checked and only count when the field is left (`InputCheck`, `CommitField`);
  10. §13's buttons were missing → on the failed card and in queue rows; per-item reasons ("2 Problems"); "Get the Original" for MP4s QuickTime can't play;
  11. failed/cancelled jobs vanished the next day, Remove erased Library rows → "Not Finished" section, Retry for cancelled jobs, taking a job off the queue keeps its files in the Library;
  12. dropping a media file hung the app → only link files ≤ 2 MB, read in the background;
  13. logs were flooded by protocol lines and held proxy passwords → yt-dlp's words plus one line per item; passwords redacted in logs and `jobs.json`;
  14. ticked but missing → channel tabs, This video / Whole playlist (N), "Scanning… N found" (title and picture after 1 s), ⌘V anywhere, text drops, collapsible Finished Today, expected quality of lists, `glassEffectID`, last mode per site, Library columns artist/kind/size;
  15. smaller ones → size estimates follow picks, archive and preset; Copy Command includes proxy and cookies; partial folder stays with its job; Retry Failed Items asks only for those; a killed Deno isn't "outdated yt-dlp"; date filters use the Mac's day; `winid` and screenshots by process ID; `cdctl smoke` only empties a folder named "smoke"; test homes keep preferences and yt-dlp's cache to themselves.
- Left for later on purpose: two same-named items inside one list with numbering "None" (reported as a problem when they clash with a known download); quitting leaves running yt-dlp processes to end on their own (M5: quit confirmation, pause on quit).
- Screenshots retaken after the review (2026-11-30, active windows): main-empty, channel-detected, queue-running, library, settings, settings-network, settings-advanced, all reviewed against §14; also looked at with a prepared queue (Not Finished rows with buttons, full height), an unavailable link and "This song / Whole playlist (246)". Fixed on the way: Library columns fit the smallest window (Quality hidden by default, switchable from the header; tooltip on Format), queue rows cut off after quick inserts, "This video is unavailable" recognised and worded for a single link.
- **Resume here next session:** M5.

### M5 System — proof: screenshots + manual checklist
- [x] `MenuBarExtra` (window style, 360 pt): clipboard card (pattern detection only, nothing is read before a click; preset menu or paste field), up to 5 active jobs with pause/cancel, "3 queued", bottom row (Open, Pause All / Resume All, Settings, Quit), offer to resume
- [x] Menu bar icon: drawn template image with progress ring (40 steps); can be hidden (Settings or ⌘-drag)
- [x] Global hotkey (Carbon, no dependency, recorder field): ⌥⌘D is macOS's own "hide the Dock" shortcut (checked with `CopySymbolicHotKeys`, enabled), so the default is ⌃⌥⌘D unless ⌥⌘D is free; warning for combinations macOS uses; links follow the same rules as the field; the answer is a notification
- [x] Notifications: finished / failed (grouped, switchable), Show in Finder, Retry; permission after the first finished download; silent in test homes
- [x] Dock: badge with the active count, progress bar tile; Dock icon only while a window is open; keeps running in the menu bar (switchable)
- [x] Quitting asks while downloads run, stops yt-dlp cleanly (SIGINT, partial files stay), never holds up a logout; nothing starts on its own at launch, interrupted jobs are offered (window question or panel); Open at login (`SMAppService`)
- [x] Screenshots: menu-bar-panel (same view in a debug window: macOS 27 ignores programmatic clicks on SwiftUI's status item), resume-offer, settings-general; all others retaken
- Evidence (2026-11-30): `TESTS OK (258 tests)`, Release build 0 warnings, `SMOKE OK`; in a throwaway copy with a test home: close → accessory policy, no window, still running; reopen from the menu and from Dock/Finder; a question brings the window; settings reach the engine without a window; quick add without a window; two running downloads → Quit: exit in seconds, 0 leftover processes, jobs saved as paused + interrupted, `.part` files kept; relaunch → "Continue 2 unfinished downloads?" → both finished. A first version of quitting deadlocked (main-actor work awaited while the main thread waits): fixed. Icons and Dock tile rendered and looked at.
- Found on the way: rows said "Processing cover…" during the whole download (the cover step comes before it); now "Downloading 3 of 3 · 21,2 MB/s · 1 s left".
- Found by the user (2026-11-30): after closing the window the welcome screen never came back (one flag meant both "tools missing" and "on screen"; reproduced and fixed, checked twice in a throwaway copy with a real install while the window was closed); opening the app showed no window when it was closed before quitting (fixed); choosing the Homebrew tools gave no hint that they are older (Homebrew's yt-dlp was the version YouTube broke) → question with the facts, way back from errors and Settings. Two Cratediggers in Spotlight: Debug builds moved to `build/Debug.noindex`.
- Manual checklist, all confirmed by the user with the Release app (2026-11-30):
  - [x] menu bar icon → panel opens; with a copied link it says "Link in the clipboard"; Download as M4A works
  - [x] ⌃⌥⌘D in another app with a copied link → "Download added" (macOS may ask once about the clipboard)
  - [x] first finished download → macOS asks about notifications; Show in Finder works
  - [x] closing the window: Dock icon goes, menu bar icon stays; badge and bar while downloading
  - [x] Quit during a download asks; next launch offers to continue
  - [x] Settings ▸ General ▸ Open at login on/off
- **Resume here next session:** the M5 review (SPEC §0.5; not reviewed yet: everything after 965869c, so also the M4 review fixes), then M6.

#### M5 review (2026-11-30, frozen 2d7c40c): 15 findings, all fixed (2026-12-01)
Tests in `ReviewM5Tests.swift`; smoke scenario 7 and two checks in scenario 4 are new.
- [x] 1 A second preset or the user's own files with the same name were converted/deleted by yt-dlp → unique working names, Cratedigger gives the final, free name (`Library/Placement.swift`; jobs with `--exec` keep yt-dlp's names)
- [x] 2 Download Again could replace a file with another item of the same page → `onlyID`; a single job that ends without any item is failed
- [x] 3 "Choose Another Folder…" skipped the checks → `JobRequest.moved(to:)`, `engine.retry(_:in:)` (own sub-folder, archive entries come along)
- [x] 4 Name check failed open → no longer needed for safety; only asks before replacing
- [x] 5 Retry of lists did nothing and said Done → only the failed items of a list that ran to its end, else the whole list; failures stay listed (`pending`) until there is an answer about their item; `retryIDs` survive pause, quit and automatic retries
- [x] 6 A list that died half-way was reported done → yt-dlp reports the end of each list (`YTDLP_LIST`); killed/crashed, broken-off, or one reason for everything (full disk, bot check …) = failed, with its button
- [x] 7 Bandcamp discographies lost all entries → links stand in for missing IDs (c418.bandcamp.com/music: 25 releases; picking one album by link checked with yt-dlp)
- [x] 8 Return right after pasting downloaded the previous link → the new text counts; a link that isn't known yet starts when it is ("Starts downloading when ready.")
- [x] 9 Hide / Hide Others removed the Dock icon → kept (checked in the app)
- [x] 10 Quitting was refused while a sheet or question was open → allowed (checked in the app with the welcome sheet and a question)
- [x] 11 Download Again lost album, album artist, track → `literalTags` (checked with yt-dlp 2026.11.23, backslashes, quotes and a leading dash included)
- [x] 12 Title request failed → folder "videos": the whole list is asked for once more, then it is an error
- [x] 13 Menu bar/hotkey lost links silently → several at once, the answer stays in the panel, a sound without notifications, never twice in the queue (checked in the app with three links at once)
- [x] 14 Two copies could share one home → lock file; the second one brings the first to the front (checked); `scripts/run.sh` uses a test home
- [x] 15 ✕ during "Adding…" cancels; processes stopped before they exist never run; a notification's Retry only if possible, and after the list is loaded; no passwords in messages, `-psecret`, `--passw`, proxies with "@"; "1,500K" and "Mbps" are refused, IPv6 and `socks://` proxies allowed; Show in Finder opens one window; the hotkey never asks for permission; Reset reaches a field that is being edited; tool repair waits for a running update, with Homebrew advice for Deno
- [x] Found on the way: names too long for the disk stopped a whole list (yt-dlp crashes on the cover) → tried again with shorter names

### M6 Polish — proof: before/after screenshots
- [x] Liquid Glass review (glass only on floating controls, no glass on content or glass-on-glass)
- [x] Accessibility: VoiceOver labels, keyboard navigation, `.help()` tooltips
- [x] Empty and error states; no layout jumps
- [x] Performance: idle CPU ≈ 0 %, memory < 150 MB with 1,000 history items
- [x] String Catalog (English, German-ready); app icon
- Evidence (2026-12-01):
  - Before/after: `docs/screenshots/m6-before-after.png` (the "before" windows are inactive); every docs screenshot retaken, light version added. Reviewed against §14 in light and dark, active and inactive.
  - Glass: the link field and the buttons are one `GlassEffectContainer` floating over the queue (`safeAreaBar`, hard edge effect); Paste (its own glass button, no longer glass on glass) morphs into Download by `glassEffectID` (checked frame by frame); card on regular material.
  - No jumps: card height the same while looking, known and failed; queue rows reserve space for their buttons; measured gap between controls and first row constant over 16 paste/clear rounds and 8 launches.
  - VoiceOver: every window listed through the Accessibility API inside the app, 0 unnamed controls (except the system's search field); queue rows read title and status and offer Pause, Resume, Retry, Cancel, Show in Finder, Show Log as actions; detection results are announced.
  - Keyboard: Tab → queue, arrows, ⇧-select, ⌫, Space, ⌘L, ⌘F, ⌘1–3, Download menu with shortcuts (driven by key events). Contrast: orange and green text mixed with the text colour.
  - Performance (Release, 1,000 history items): 0–0.1 % CPU idle, 48–61 MB footprint; Debug while downloading 4 % (was 18 %: the list is saved only when something worth keeping changed, unchanged jobs aren't encoded again, the Library is cached, logs stay on disk).
  - String Catalogs: 401 texts (app), 133 (kit), `scripts/strings.sh`; checked with doubled texts (`-NSDoubleLocalizedStrings YES`): nothing untranslated, layouts hold.
  - App icon: `App/Resources/AppIcon.icon` (Icon Composer document; record, crate, arrow), rendered with `ictool` for Default, Dark, Tinted, Clear and down to 16 px; also in the Dock progress tile, About and the welcome screen.
  - Also: the window remembers its frame, Library marks missing files, About credits, Help ▸ Supported Sites.
  - 300 tests, Release build 0/0, smoke 37/37.

#### Small review after M6 (2026-12-01, frozen d2c9e80): naming, moving, replacing and saving files only; 8 findings, all fixed
Tests: `ReviewFilesTests.swift`; 1, 4 and 8 also proven with the real yt-dlp and ffmpeg offline, before and after (the reviewer's own tests).
- [x] 1 A conversion interrupted by pause, quit or a full disk was delivered as a finished, cut-off song (and could replace the old file) → half results are deleted before every run
- [x] 2 "Download it again" could offer, and replace, another song's file → the newest Library entry for the path decides, "Where from" must agree, unknown files are never offered
- [x] 3 `replaces` was only a path → replaced only if it still is the very file that was asked about, by its own item, once; the old file goes to the Trash
- [x] 4 `-o` in the extra arguments switched the protection off → the working name comes last, made from the user's template
- [x] 5 An unreadable `jobs.json` counted as a first launch and was overwritten → set aside (or left alone), the backup comes back
- [x] 6, 7 Half copies on external disks could be listed as finished, or stayed after Cancel/Remove → removed whenever a run ends or a job goes; leftovers are matched by their whole ID
- [x] 8 Two items with one title and long, similar IDs shared a working name → the end of the ID is used

### M7 Docs & release — proof: repo + release (after the user's OK)
- [x] README (features, screenshots, install, "Open Anyway", first launch, shortcuts, known limits, build from source, privacy, credits, legal note)
- [x] CHANGELOG (1.0.0), LICENSE (MIT, printMoney)
- [x] `scripts/release.sh` → `build/Cratedigger.zip`
- [x] `.github/workflows/ci.yml` (runner label checked against runner-images)
- [x] ASK USER (four yes, 2026-12-01: clean the old commits, public repo, push, release) → https://github.com/printMoney/cratedigger, release v1.0.0
- Evidence (2026-12-01):
  - `scripts/release.sh` → `RELEASE OK (1.0.0)`: 310 tests, Release build 0 errors/0 warnings, versions agree (project, `AppInfo.kitVersion`, CHANGELOG), ad-hoc signature, no path from this Mac in the bundle; zip about 2.9 MB, unpacked copy passes `codesign --verify --deep --strict` and shows its window with a test home. It builds in `build/Release.noindex`, so the copy the user runs stays untouched.
  - `scripts/smoke.sh` → `SMOKE OK` (37 checks).
  - Found on the way: the Release binary held 143 paths with the home folder → `DEPLOYMENT_POSTPROCESSING` (Release) strips symbols; the dSYM stays on this Mac.
  - CI: only the `xcode-27` runner image has Xcode 27 (27.2 selected; default there is 27.1). First run: with the first push.
  - Personal data (all tracked files and all commits): authors are only the no-reply address; no tokens, home paths, IP addresses or large/unwanted files (binaries are only the screenshots). Two hits (a first name in a test, a channel's public contact address in a fixture), removed from the old commits before the first push; final state identical, backup of the old history in `build/history-backup-before-cleanup.bundle`. Also checked: text in all 42 pictures ever committed, IP addresses, tokens, computer names.
  - Release v1.0.0: `Cratedigger.zip` (3.0 MB, SHA-256 `b290eca1…`), the public download is identical to the verified zip.

- [x] Homebrew (asked for by the user, 2026-12-01): cask `printmoney/tap/cratedigger` in the user's public tap `printMoney/homebrew-tap`; README, release script. The official cask list takes only notarised apps.
  - Evidence: a Homebrew of its own in the scratchpad (own prefix, home and trust list; app folder there): `brew style` and `brew audit --cask --strict --online` exit 0; `install --cask printmoney/tap/cratedigger` (public zip, checksum ok, trusts only this cask, signature ok, caveat shown), `livecheck` 1.0.0, `upgrade` 0.9.0 → 1.0.0, `uninstall`: all exit 0. After the push (tap commit `54f1944`): the public command in a Homebrew without the tap, straight from GitHub: exit 0, signature ok. Not run: `--zap`, and an install into /Applications on this Mac.

### M8+ Should items (in order)
- [ ] 1. Subscriptions with scheduled sync (§8)
- [ ] 2. Split full-album uploads by chapters (verify tags)
- [ ] 3. YouTube search from the smart field (`ytsearch20:`)
- [ ] 4. URL scheme, bookmarklet, Services menu, App Intents
- [ ] 5. Apple Music hand-off
- [ ] 6. Clip download (`--download-sections`)
- [ ] 7. HEVC preset, Sparkle, CI release workflow

## Must items (SPEC §15) — ticked only with evidence

| # | Must item | Milestone | Evidence |
|---|---|---|---|
| [x] 1 | Tool manager and onboarding | M2 | Fresh-folder install via `cdctl` and via the app (screenshots), versions in Settings ▸ Tools; 13 tests (M2) |
| [x] 2 | Smart field, multi-link, classifier, probe, detection card | M1, M3, M4 | Classifier and link-extractor tests (M1); probe tests and smoke (M3); smart field and detection card with a real channel (`channel-detected.png`), two links pasted at once → two finished jobs (M4) |
| [x] 3 | Presets + `ArgumentBuilder` with golden tests | M1, M4 | Appendix B exact + golden files for 6 presets × 7 kinds (M1); preset picker in the action cluster and Settings ▸ Music/Video (M4 screenshots) |
| [x] 4 | Queue engine, line protocol, pause/resume/cancel, parallel, logs, Copy command | M3, M4 | Engine tested (M3: pause/resume/cancel/retries/parallel, log, command line); queue with hover actions, log sheet, Copy Command, saved logs; real 3-track download from the window (M4, `queue-running.png`) |
| [x] 5 | Channel archive: chronological numbering, archive file, filters, item picker | M1, M3, M4 | Numbering, archive and re-check proven in smoke 4 (M3); "stop after 3" in a real download from the window, item picker clicked through (None, All, ticks, Newest N), album picks verified on a real Releases tab (M4) |
| [x] 6 | Cover hook and tag rules | M1, M3 | CoverProcessor fixtures; smoke 1–4: square covers, title/artist tags, comment = source URL, track numbers 243/242/241 (M3) |
| [x] 7 | Error interpreter | M1, M3, M4 (buttons) | Every §13 row + "Not found" + "No Videos tab" tested (42 sample lines, incl. real smoke lines); smoke 6 shows the friendly error (M3) |
| [x] 8 | Menu bar extra, clipboard card, global hotkey | M5 | Checked in-process and by screenshot (`menu-bar-panel.png`, `settings-general.png`); real click and key press confirmed by the user (checklist, M5) |
| [x] 9 | Library, Settings, notifications, Dock badge, keep-awake | M4, M5 | Library and Settings (M4 screenshots and tests); keep-awake in the engine (M3); Dock badge and progress, notification logic tested, real notifications and Dock confirmed by the user (checklist, M5) |
| [x] 10 | README + screenshots, LICENSE, CHANGELOG, CLAUDE.md; GitHub repo (after asking) | M7 | README with screenshots, LICENSE, CHANGELOG, CLAUDE.md; public repo and release v1.0.0 after the user\'s OK (M7) |

## Items the brief marks "(verify)" — results go here

| Item | Result |
|---|---|
| AV1 sort `-S vcodec:av01,…` unlocks 1440p/4K without re-encode | 2026-11-22 smoke on an AV1-capable Mac: for a video without AV1 the sort picked **VP9** (in MP4, `isPlayable = false`). Fixed with `-f "bv*[vcodec!^=vp]+ba/b[vcodec!^=vp]/bv*+ba/b"` + the AV1 sort → H.264 for that video, playable. A real 4K AV1 video is still to be tried. |
| Date filters in `--match-filters` applied after full extraction | |
| `--flat-playlist --lazy-playlist --break-on-existing` stops at the first archived item | Confirmed 2026-11-22 (smoke 4): after archiving the 3 newest uploads the check returned 0 new items in ~2 s. |
| yt-dlp one-file vs zip start-up time | 2026-11-22, yt-dlp 2026.10.26 on this Mac, `--version` × 5: one-file 5.05–5.21 s every launch (it unpacks itself each time), zip build 0.21–0.25 s (Homebrew: 0.52 s). → Install the zip build: unpacked `yt-dlp_macos` + `_internal/` (124 MB, includes `yt_dlp_ejs`). Both assets matched `SHA2-256SUMS`. |
| ALAC regression (`--audio-format alac` alone gives AAC) | Confirmed 2026-11-22 on yt-dlp 2026.10.26 with a local Opus file: alone → `aac`; with `--postprocessor-args "ExtractAudio+ffmpeg_o:-c:a alac"` → `alac`. Smoke 3b checks it on every run (ffprobe → `alac`). |
| Premium cookies pick higher-bitrate streams | cannot verify without Premium |
| Split chapters tags/cover (v1.1) | |

## File list (planned)

```
Cratedigger.xcodeproj/project.xcproj      JSON project (app target, synchronized App/ folder, local package)
App/
  CratediggerApp.swift                     custom @main: --cover CLI mode, else SwiftUI
  Scenes/      MainWindow, MenuBarPanel, SettingsScene
  State/       AppModel (@MainActor @Observable bridge to the engine), SmartFieldModel, Settings (AppStorage keys)
  System/      DockTileController, ActivationPolicy, HotkeyManager, PasteboardDetector, MenuBarIcon,
               NotificationsController, LoginItem, DemoStates (DEBUG screenshots)
  Views/Home/          DownloadsView, SmartField, DetectionCard, ActionCluster, OptionsSheet, ItemPicker
  Views/Queue/         QueueList, JobRow, JobLogView
  Views/Library/       LibraryView
  Views/Subscriptions/ SubscriptionsView
  Views/Settings/      General, Music, Video, Network, Tools, Advanced
  Views/Onboarding/    OnboardingView
  Views/Components/    QualityBadge, KindChip, StatusChip, Thumbnail, EmptyState, FolderPill
  Resources/   Assets.xcassets (AppIcon, AccentColor), Localizable.xcstrings, Info.plist, Cratedigger.entitlements
Packages/CratediggerKit/
  Package.swift
  Sources/CratediggerKit/
    AppInfo.swift (name constant, bundle ID), Paths.swift (overridable base folders)
    Detect/   LinkExtractor, URLNormalizer, URLClassifier (LinkKind, Site), ModeRules
    Probe/    ProbeService, ProbeModels, QualityBadge
    Recipes/  Preset, DownloadOptions, ArgumentBuilder, FilenameTemplates, MatchFilters, ShellQuote, TemplatePreview
    Engine/   DownloadEngine, JobRunner, LineProtocolParser, QualityVerdict, ErrorInterpreter, Job (spec/state/snapshot), JobLog
    Tools/    ToolManager, ToolManifest, ToolKind, ToolSources (+ Checksums), HTTPClient
    Cover/    CoverProcessor, CoverCLI
    Library/  Store, Models (JobRecord, HistoryEntry, Subscription), ArchiveFile
    System/   NotificationText, AppleMusicHandoff, KeepAwake, Capabilities, WhereFroms, DiskSpace, Playability
  Sources/cdctl/main.swift                 dev CLI: classify, args, probe, download, cover, tools
  Tests/CratediggerKitTests/               Swift Testing + Fixtures/ (URLs, stdout logs, stderr samples, probe JSON)
scripts/  build.sh test.sh run.sh smoke.sh screenshots.sh release.sh
docs/     PLAN.md screenshots/
README.md LICENSE CHANGELOG.md CLAUDE.md .gitignore .github/workflows/ci.yml
```

## Main risks and mitigations

1. **JSON project format is new (Xcode 27.2).** If `xcodeproj`/`xcodebuild` misbehave → XcodeGen 2.47 (installed) → last resort: ask the user to create a blank project.
2. **YouTube blocking during smoke tests** (bot check, HTTP 429, missing formats). → Balanced/Gentle pacing, retries, Deno for JS challenges; if a URL stops working, ask the user for a replacement (never skip).
3. **Brief items marked (verify)** may not match real yt-dlp behaviour. → Prove each with a real run; ground truth wins; record results above.
4. **SwiftData vs Swift 6 strict concurrency.** → Sendable DTOs across actors; spike first; fallback documented in the decisions log.
5. **Cover hook** runs the app binary from yt-dlp (paths with spaces; must always exit 0). → Shell-quoting tests, end-to-end smoke check of `attached_pic` width == height; FFmpeg crop fallback.
6. **Menu bar / Dock / pasteboard gaps in SwiftUI** (activation-policy switching, opening the panel for a screenshot, pasteboard privacy alerts). → Small AppKit bridges; detection APIs only.
7. **Gatekeeper** (app not notarised; downloaded tools). → Ad-hoc signing, clear quarantine, README "Open Anyway".
8. **Liquid Glass API details on SDK 27.2.** → Compile against the SDK, review screenshots.
9. **CI runner with Xcode 27** may not exist yet. → Check the runner-images list; if none, CI builds the package only and documents it.
10. **Upstream ALAC bug** may get fixed or change. → Regression test with `ffprobe`.
