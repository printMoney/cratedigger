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
- [ ] Template live-preview renderer (`%(…)s` mini engine for the Settings preview)
- [x] `ArgumentBuilder` (pure): Appendix B exact; invariants for every preset × kind (42 combos); 16 behaviour tests
- [ ] Golden files per preset × kind (exact arrays, record mode) — only Appendix B is exact so far
- [x] `ShellQuote` (Copy command, shell-style split of extra args)
- [ ] `LineProtocolParser` (ITEM / PROGRESS / PP / DONE, missing keys) + quality verdict from `YTDLP_DONE`
- [ ] `ErrorInterpreter` (every §13 row tested with real sample lines)
- [ ] `CoverProcessor` + `CoverCLI` (pillarbox, letterbox, both, blurred background, full-bleed, square, tiny, 4:3 hqdefault); always exit 0 (`CoverCLI` is a stub that exits 0)
- Evidence so far (2026-11-22): `scripts/test.sh` → `TESTS OK (68 tests)` in 11 suites; `scripts/build.sh` → `BUILD OK (Release)`, 0 warnings.
- **Resume here next session:** LineProtocolParser → ErrorInterpreter → CoverProcessor/CoverCLI → preview renderer → golden files → reach ≥ 120 tests → commit "feat: kit core (M1)".
- Decisions made in M1: artist-release jobs (Releases/Playlists tabs, Bandcamp discography) put each album in a sub-folder via `%(playlist_title)s/` in `-o` (the only folder part allowed); non-YouTube channels use `%(channel,uploader)s` for album tags (SoundCloud has no `channel`); folder names replace `/ : $ \` with look-alikes (yt-dlp expands `$VARS` in paths); the AV1 `-S` sort may prefer VP9 when a video has no AV1 — must be checked with a real run in M3 before relying on it.

### M2 Tools — proof: fresh tools folder → all three installed; versions print from the app and `cdctl`
- [ ] `ToolManifest` + `ToolManager` (install, SHA-256 verify, update check once a day, stable/nightly, Homebrew option)
- [ ] Recovery: ad-hoc `codesign`, clear quarantine, retry
- [ ] Measure yt-dlp one-file vs zip start-up, keep the faster (verify)
- [ ] `cdctl tools install|versions`
- [ ] Onboarding UI (one button, real progress), Settings ▸ Tools
- Evidence:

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
| [ ] 1 | Tool manager and onboarding | M2 | |
| [ ] 2 | Smart field, multi-link, classifier, probe, detection card | M1, M3, M4 | |
| [ ] 3 | Presets + `ArgumentBuilder` with golden tests | M1 | |
| [ ] 4 | Queue engine, line protocol, pause/resume/cancel, parallel, logs, Copy command | M3, M4 | |
| [ ] 5 | Channel archive: chronological numbering, archive file, filters, item picker | M1, M3, M4 | |
| [ ] 6 | Cover hook and tag rules | M1, M3 | |
| [ ] 7 | Error interpreter | M1, M3 | |
| [ ] 8 | Menu bar extra, clipboard card, global hotkey | M5 | |
| [ ] 9 | Library, Settings, notifications, Dock badge, keep-awake | M4, M5 | |
| [ ] 10 | README + screenshots, LICENSE, CHANGELOG, CLAUDE.md; GitHub repo (after asking) | M7 | |

## Items the brief marks "(verify)" — results go here

| Item | Result |
|---|---|
| AV1 sort `-S vcodec:av01,…` unlocks 1440p/4K without re-encode | |
| Date filters in `--match-filters` applied after full extraction | |
| `--flat-playlist --lazy-playlist --break-on-existing` stops at the first archived item | |
| yt-dlp one-file vs zip start-up time | |
| ALAC regression (`--audio-format alac` alone gives AAC) | |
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
    Recipes/  Preset, DownloadOptions, ArgumentBuilder, FilenameTemplates, MatchFilters, ShellQuote
    Engine/   DownloadEngine, JobRunner, LineProtocolParser, ErrorInterpreter, Job (spec/state/snapshot), LogBuffer
    Tools/    ToolManager, ToolManifest, ToolSources, FileDownloader, Checksums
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
