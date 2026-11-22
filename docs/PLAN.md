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
| Persistence | SwiftData via `@ModelActor`, Sendable DTOs across actors (spike in M3; fallback documented there) | SPEC §4 |
| Hotkey | decided in M5 (Carbon `RegisterEventHotKey`, no dependency, unless the recorder UI needs KeyboardShortcuts) | fewer dependencies |
| Screenshots | DEBUG-only `--demo-state <name>` launch argument puts the UI in a fixed state; `screencapture -l <windowID>` captures only our window | deterministic, no Accessibility permission, never captures the user's other windows |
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
- **Resume here next session:** first the adversarial review of the M2 diff (`git diff 55229f0..415a264`, SPEC §0.5), then M3 Engine (JobRunner → DownloadEngine → ProbeService → `cdctl probe|download` → smoke scenarios).

### M3 Engine — proof: smoke scenarios 1–6 pass via `cdctl`
- [ ] `JobRunner` (Process with argv, line reading, PATH, SIGINT pause, cancel cleanup)
- [ ] `DownloadEngine` actor (parallel limit, queue, retry, events ≤ 10 Hz, `--limit-rate`, `-N 4` video)
- [ ] `ProbeService` (single `-J` with preset selector; `--flat-playlist -J`; streamed scan; 10-min cache)
- [ ] Quality badge from probe and from `YTDLP_DONE`
- [ ] Store: history, queue (resume after relaunch), subscriptions model
- [ ] Where-from xattr, playability check, disk-space estimate, keep-awake
- [ ] `cdctl probe|download|cover|args`
- [ ] `scripts/smoke.sh` scenarios 1–6 → `SMOKE OK`
- Evidence:

### M4 Main window — proof: screenshots reviewed against §14
- [ ] `NavigationSplitView`: Downloads (badge), Library, Subscriptions; window min 900×600, remembers frame
- [ ] Smart field: glass capsule, ⌘V anywhere, drag & drop (URLs, text, `.webloc`), Return downloads, 300 ms debounce
- [ ] Detection card (thumbnail, title, channel, kind chip, estimate, quality badge)
- [ ] Action cluster in `GlassEffectContainer` (mode, preset, folder pill, Options, Download)
- [ ] Options sheet (numbering, cover, tags, filters, item picker, subtitles, SponsorBlock, pace, extra args, Copy command)
- [ ] Queue (Active / Queued / Finished today, row progress, hover actions, context menu, log viewer)
- [ ] Library table (search, sort, Quick Look, reveal, re-download, remove / Trash with confirmation)
- [ ] Duplicate detection (focus queued job; "Downloaded on … Download again?")
- [ ] Settings scene: General, Music, Video, Network, Tools, Advanced
- [ ] Screenshots: main window empty, channel detected, queue running, Settings
- Evidence:

### M5 System — proof: screenshots + manual checklist
- [ ] `MenuBarExtra` (window style, ~360 pt): clipboard card via pasteboard detection, active jobs, bottom row
- [ ] Menu bar icon with progress ring (template image); can be hidden
- [ ] Global hotkey ⌥⌘D (configurable) → download clipboard link, confirm by notification
- [ ] Notifications (permission after first finished download; grouped; Show in Finder / Retry)
- [ ] Dock badge + progress tile; Dock icon only while a window is open; keep running in menu bar
- [ ] Quit confirmation with active jobs; resume offer on next launch; launch at login
- [ ] Screenshot: menu bar panel
- Evidence:

### M6 Polish — proof: before/after screenshots
- [ ] Liquid Glass review (glass only on floating controls, no glass on content or glass-on-glass)
- [ ] Accessibility: VoiceOver labels, keyboard navigation, `.help()` tooltips
- [ ] Empty and error states; no layout jumps
- [ ] Performance: idle CPU ≈ 0 %, memory < 150 MB with 1,000 history items
- [ ] String Catalog (English, German-ready); app icon
- Evidence:

### M7 Docs & release — proof: repo + release (after the user's OK)
- [ ] README (features, screenshots, install, "Open Anyway", build from source, credits, legal note)
- [ ] CHANGELOG, LICENSE (MIT)
- [ ] `scripts/release.sh` → `build/Cratedigger.zip`
- [ ] `.github/workflows/ci.yml` (runner label checked against runner-images)
- [ ] ASK USER → `gh repo create`, push, `gh release create v1.0.0`
- Evidence:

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
| [ ] 2 | Smart field, multi-link, classifier, probe, detection card | M1, M3, M4 | |
| [~] 3 | Presets + `ArgumentBuilder` with golden tests | M1 | Kit done: Appendix B exact + golden files for 6 presets × 7 kinds (M1). Preset picker UI in M4. |
| [ ] 4 | Queue engine, line protocol, pause/resume/cancel, parallel, logs, Copy command | M3, M4 | |
| [ ] 5 | Channel archive: chronological numbering, archive file, filters, item picker | M1, M3, M4 | |
| [~] 6 | Cover hook and tag rules | M1, M3 | M1: CoverProcessor fixtures + offline end-to-end run (720×720 `attached_pic`, tags). Real YouTube smoke in M3. |
| [~] 7 | Error interpreter | M1, M3 | M1: every §13 row tested (37 sample lines). Add smoke-run lines in M3. |
| [ ] 8 | Menu bar extra, clipboard card, global hotkey | M5 | |
| [ ] 9 | Library, Settings, notifications, Dock badge, keep-awake | M4, M5 | |
| [ ] 10 | README + screenshots, LICENSE, CHANGELOG, CLAUDE.md; GitHub repo (after asking) | M7 | |

## Items the brief marks "(verify)" — results go here

| Item | Result |
|---|---|
| AV1 sort `-S vcodec:av01,…` unlocks 1440p/4K without re-encode | |
| Date filters in `--match-filters` applied after full extraction | |
| `--flat-playlist --lazy-playlist --break-on-existing` stops at the first archived item | |
| yt-dlp one-file vs zip start-up time | 2026-11-22, yt-dlp 2026.10.26 on this Mac, `--version` × 5: one-file 5.05–5.21 s every launch (it unpacks itself each time), zip build 0.21–0.25 s (Homebrew: 0.52 s). → Install the zip build: unpacked `yt-dlp_macos` + `_internal/` (124 MB, includes `yt_dlp_ejs`). Both assets matched `SHA2-256SUMS`. |
| ALAC regression (`--audio-format alac` alone gives AAC) | Confirmed 2026-11-22 on yt-dlp 2026.10.26 with a local Opus file: alone → `aac`; with `--postprocessor-args "ExtractAudio+ffmpeg_o:-c:a alac"` → `alac`. Re-check with ffprobe in smoke runs. |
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
