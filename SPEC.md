# Cratedigger — build brief for Claude Code

*A native macOS app for yt-dlp, built for crate diggers. "Cratedigger" is a working name: keep it in one constant so a rename is trivial.*
*Brief version: 2026-11-22. Recipes verified against yt-dlp 2026.10.26.*

**How to use this file:** it lives at the root of the project folder `~/claude/yt-dlp UI`. Open that folder in Claude Code (model **Opus 5.5**, effort **Max**, permission mode **Auto** if offered). Send the kickoff prompt from **Appendix A**, answer its questions, then send the `/goal` line from Appendix A.

---

## TL;DR (for the human)

- **Paste anything**: a song, video, playlist, album, a whole channel, or a pile of links. Cratedigger recognises it instantly with URL rules (no AI) and shows exactly what you will get before you download.
- **Smart, honest defaults**: music → M4A with **no re-encode**; video → MP4 that plays on your Mac with **no re-encode**. MP3, Opus "original" and lossless are one click away. Every choice shows a badge: "No re-encode ✓" or "Converts".
- **Channel archive (the signature feature)**: best audio, square cover art, clean tags, numbering 001 → oldest to newest that never shifts, and re-runs fetch only new uploads.
- **Menu bar icon** while the app runs: download the link in your clipboard, watch progress, pause/resume.
- **Queue** with parallel jobs, pause/resume, retry, logs and "Copy command" (the exact yt-dlp line).
- **Library** of everything downloaded; **Subscriptions** keep channels in sync (v1.1 if time allows).
- **Self-maintaining**: installs and updates its own yt-dlp, FFmpeg and Deno (Deno is now required for full YouTube support).
- **Native**: SwiftUI + Liquid Glass, Apple Silicon only, macOS 26+, open source on your GitHub.

What changes versus the commands in your old cheatsheet:

| Old habit | Problem | New default |
|---|---|---|
| `-x --audio-format mp3 --audio-quality 0` | Re-encodes every YouTube track (Opus/AAC → MP3), so you lose quality you can't get back | M4A: YouTube's own AAC stream, remuxed, zero extra loss |
| `%(playlist_index)s` or `--playlist-reverse` + `%(autonumber)s` + `--playlist-start 14` | Numbers flip, or restart at 1 when you resume | Stable chronological numbers + an archive file, so a re-run only adds new items |
| `--recode mp4` | Re-encodes every video (slow, lossy) | Remux only, picking streams that already play on a Mac |
| `--ignore-errors --no-abort-on-error --no-warnings` | Already defaults; hiding warnings hides useful errors | The app reads warnings and turns them into plain-English fixes |

---

## 0. Instructions for Claude Code (read first)

1. You are building a complete, shippable, open-source macOS app in one session. The user is not a programmer, so make sensible decisions yourself, explain only what they need to know, and never leave the build broken.
2. **Ground truth beats this brief.** yt-dlp changes monthly. Before relying on a flag, confirm it in `yt-dlp --help` of the installed version and prove the behaviour with a real run. Items marked **(verify)** were not tested in the brief's sandbox.
3. Work in milestones (§16). After each one: build (0 errors, 0 warnings), run tests, run the smoke checks that apply, commit, tick `docs/PLAN.md`, and post a 3-line status. Don't stop between milestones unless blocked.
4. **Verify UI by looking at it.** Launch the app, capture screenshots (`screencapture -x` or `-l <windowID>`), read them, compare against §14, and fix differences. If capture fails, ask the user to grant Screen Recording permission to the app running you (Terminal or the Claude desktop app).
5. Use subagents for isolated research and for an adversarial review of each milestone's diff against this brief. Ask them to report only gaps that affect correctness or the brief's requirements.
6. **Ask the user before** creating the GitHub repo, pushing, publishing a release, deleting anything outside the project folder, or installing anything system-wide beyond the Homebrew tools in §3.
7. Keep `CLAUDE.md` short: build/test/run commands, conventions, and gotchas you discover. Keep the plan in `docs/PLAN.md`.
8. Security: spawn processes with argument arrays (never `sh -c` with user input). Always put `--` before URLs passed to yt-dlp so a pasted "URL" can never become an option. Accept only `http(s)` URLs and the `ytsearch` prefix.
9. The project folder is `~/claude/yt-dlp UI`, and its path contains a space: quote every path in scripts, build settings and commands. Name the Xcode project, targets and repo "Cratedigger" (no spaces) inside it.

---

## 1. Product principles (in priority order)

1. **As-is first.** Never re-encode unless the chosen output requires it. Prefer remuxing (a lossless container change). Always tell the user which will happen.
2. **Understands links deterministically.** URL patterns plus yt-dlp metadata. No AI, and no network calls except to the site being downloaded from, GitHub and the tool hosts in §12.
3. **Simple on top, full power underneath.** Presets cover 95 % of use. An Options sheet, an "Extra yt-dlp arguments" field and "Copy command" cover the rest.
4. **Polite and resilient.** Pacing for big channels, retries with backoff, resumable jobs, no lost progress.
5. **Native and light.** System components and materials, near-zero idle CPU, no Electron, no web views, no telemetry.

## 2. Decisions already made (don't relitigate)

| Topic | Decision |
|---|---|
| Name and ID | Working name **Cratedigger**. Bundle ID `io.github.<github-username>.cratedigger` (get the username via `gh api user --jq .login`). |
| Platform | Deployment target **macOS 26.0** (Liquid Glass baseline). Build with the newest installed Xcode (27.x expected; Xcode 27 needs macOS 26.6+). **arm64 only.** Put macOS 27-only APIs behind `if #available(macOS 27, *)`. |
| Language | Swift 6 language mode with strict concurrency. SwiftUI first; AppKit only where SwiftUI can't do the job (Dock tile, pasteboard detection, NSWorkspace, activation policy). Swift Testing for tests. |
| Engine | Official yt-dlp release + FFmpeg/FFprobe + Deno, installed and updated by the app (§12). Homebrew copies can be used instead if the user chooses. No embedded Python. |
| Distribution | Open source on the user's GitHub, **MIT** license (user may switch to GPL-3.0). Not sandboxed (it must run helper binaries and write anywhere). Hardened runtime on. Not notarised (no paid developer account assumed); the README explains "Open Anyway". |
| Defaults | Music: M4A, no re-encode. Video: MP4 that plays on this Mac, no re-encode. Channels: archive mode with chronological numbering. Default folders `~/Music/Cratedigger` and `~/Movies/Cratedigger` (avoids privacy prompts for Desktop/Documents/Downloads). |
| Telemetry | None. |

## 3. Phase 0 — environment check (do first; report in one list)

Check: `sw_vers`, `uname -m` (must be `arm64`), `xcodebuild -version` (full Xcode required; if only the Command Line Tools are present, stop and ask the user to install Xcode from the App Store, then run `sudo xcode-select -s /Applications/Xcode.app/Contents/Developer`), `swift --version`, `brew --version`, `gh --version` and `gh auth status`, `git config user.name` / `user.email`.

Ask once, in one batch, to install what is missing: Homebrew (the user runs the official install command), then `brew install gh` and, only if needed for the project file (§4), `xcodegen`. For development convenience `brew install yt-dlp ffmpeg deno` is fine, but the app's own tool manager must work without Homebrew.

## 4. Tech stack and repo layout

**Project file** (choose what works with the installed Xcode, verify with `xcodebuild -list` plus a build plus opening it in Xcode, and record the choice in CLAUDE.md):
1. Xcode **27.2+**: use the JSON project format (`Cratedigger.xcodeproj/project.xcproj`, open-source spec and Swift package: `github.com/apple/xcode-project-format`). Use synchronized folders so adding files never needs a project edit.
2. Older Xcode: XcodeGen `project.yml` with `syncedFolder` sources (note: open XcodeGen issues with Xcode 27.2).
3. Last resort: ask the user to create a blank project in Xcode (File ▸ New ▸ Project ▸ macOS ▸ App, name "Cratedigger", SwiftUI, Swift Testing) in this folder, then take over.

**Code structure:** all logic in a local Swift package `CratediggerKit` (no UI) so it can be tested fast with `swift test`. The app target is thin SwiftUI. A small dev CLI `cdctl` (executable target in the package) drives the same engine for smoke tests without UI.

**Persistence:** SwiftData through a `@ModelActor` for history, queue and subscriptions; presets as Codable JSON files (exportable). If SwiftData fights Swift 6 concurrency, switch to GRDB. Your call; document it.

**Dependencies:** avoid unless clearly worth it. Acceptable: `KeyboardShortcuts` (sindresorhus) for the global hotkey recorder, or a ~50-line Carbon hotkey instead; `Sparkle` only in v1.1.

```
yt-dlp UI/                      # project root (~/claude/yt-dlp UI)
  SPEC.md                       # this file; keep it at the root
  Cratedigger.xcodeproj         # JSON .xcproj (Xcode 27.2+) or generated
  App/
    CratediggerApp.swift        # custom @main entry: `--cover` CLI mode, else SwiftUI scenes
    Scenes/  MainWindow, MenuBarPanel, SettingsScene
    Views/   Home/ Queue/ Library/ Subscriptions/ Settings/ Onboarding/ Components/
    Resources/ Assets.xcassets (or AppIcon.icon), Localizable.xcstrings, Info.plist, Cratedigger.entitlements
  Packages/CratediggerKit/
    Package.swift
    Sources/CratediggerKit/
      Detect/   LinkExtractor, URLNormalizer, URLClassifier
      Probe/    ProbeService, ProbeModels
      Recipes/  Preset, DownloadOptions, ArgumentBuilder (pure), FilenameTemplates
      Engine/   DownloadEngine (actor), JobRunner (Process), LineProtocolParser, ErrorInterpreter
      Tools/    ToolManager, ToolManifest
      Cover/    CoverProcessor (CoreGraphics), CoverCLI
      Library/  Store, Models (Job, Item, HistoryEntry, Subscription), ArchiveFile
      System/   Notifications, AppleMusicHandoff, KeepAwake, Capabilities (AV1 decode)
    Sources/cdctl/   main.swift  (dev CLI: probe, download, cover)
    Tests/CratediggerKitTests/  + Fixtures/ (URLs, stdout logs, stderr samples, images)
  scripts/  build.sh  test.sh  run.sh  smoke.sh  screenshots.sh  release.sh
  docs/     PLAN.md  screenshots/
  README.md  LICENSE  CHANGELOG.md  CLAUDE.md  .gitignore  .github/workflows/ci.yml
```

## 5. Architecture

Data flow: **Input** → `LinkExtractor` (finds 1…n URLs in pasted or dropped text) → `URLClassifier` (instant, offline) → `ProbeService` (yt-dlp metadata) → user confirms preset and options → `ArgumentBuilder` (pure function: options → `[String]`) → `DownloadEngine` queues a Job → `JobRunner` spawns a yt-dlp `Process` and parses the line protocol (§11) → UI updates, throttled to ≤ 10 Hz → finished files go to the Library, notifications fire, optional Apple Music hand-off.

Rules:
- **`ArgumentBuilder` is the heart of the app.** Pure, deterministic, golden-tested: for every preset × link kind there is a test asserting the exact argument array (Appendix B shows one full example).
- **The app decides folders; yt-dlp decides filenames.** The app computes and sanitises the destination folder (e.g. `~/Music/Cratedigger/<Channel>`) after probing and passes it with `-P`. Templates in `-o` never contain folder parts. The archive file lives in that folder.
- One yt-dlp process per job. Playlist and channel jobs run their items sequentially inside that process (polite). Up to N jobs in parallel (default 3, setting 1–6).
- Every job stores its full argument list. "Copy command" reproduces it shell-quoted with absolute tool paths.
- **Pause** = send SIGINT (partial files stay). **Resume** = run the same command again (yt-dlp continues `.part` files; the archive skips finished items). **Cancel** = SIGINT, then delete the job's temp folder.
- Quitting with active jobs asks for confirmation; on next launch, offer to resume.
- Keep the Mac awake while downloading (`ProcessInfo.processInfo.beginActivity(options: [.idleSystemSleepDisabled, .userInitiated], …)`); release when idle.
- Never duplicate: if a URL is already queued, focus that job; if it is in the Library, say "Downloaded on <date>. Download again?".
- Before a big job, estimate size (duration × bitrate) and warn if free disk space is too low.

## 6. Link detection (no AI)

**LinkExtractor:** `NSDataDetector` for links in pasted or dropped text, `.webloc`/`.url` files, and one-per-line lists. Several links make a batch (one job each, shared preset). Debounce typing by 300 ms.

**URLNormalizer:** add a missing scheme; strip tracking parameters (`si`, `feature`, `pp`, `ab_channel`, `utm_*`, `t`); keep `v` and `list`. A channel URL without a tab becomes `/videos`.

**URLClassifier → `LinkKind`**, instantly and offline:

| Examples | Kind | Default behaviour |
|---|---|---|
| `youtube.com/watch?v=ID`, `youtu.be/ID`, `/shorts/ID`, `/live/ID`, `/embed/ID`, `m.youtube.com`, `youtube-nocookie.com`, `music.youtube.com/watch?v=ID` | video / song | single item |
| watch URL that also has `list=PL…` or `list=OLAK5uy_…` | video inside playlist | inline choice: **This video** (default) / **Whole playlist (N)** |
| `list=RD…` (Mix/Radio), `list=WL`, `LL`, `LM` | auto mix / private list | single video by default; private lists need cookies |
| `/playlist?list=PL…`, `UU…`, `FL…` | playlist | playlist-order numbering |
| `/playlist?list=OLAK5uy_…`, `music.youtube.com/browse/MPREb_…` | album | track order; album tags from the playlist |
| `/@handle`, `/channel/UC…`, `/c/name`, `/user/name` (optional tab) | channel | archive mode; tab picker: **Videos** (default), Releases, Shorts, Live, Playlists |
| `music.youtube.com/channel/UC…`, `/@handle/releases` | artist releases | albums as sub-playlists |
| `/results?search_query=…`, or plain text that isn't a URL | search | "Search YouTube for …" via `ytsearch20:` (Should) |
| `soundcloud.com/user/track`, `/user/sets/name`, `/user`, `/user/tracks`, `/likes`, `on.soundcloud.com/…` | track / set / artist | |
| `artist.bandcamp.com/track/x`, `/album/x`, artist root or `/music` | track / album / discography | |
| Mixcloud, Vimeo, archive.org `/details/…`, Twitch, X, Instagram, TikTok, Reddit, Dailymotion, Bilibili | per site | |
| any other `http(s)` URL | unknown | "Let yt-dlp try"; the probe decides |

Write table-driven tests with at least 60 URLs, including edge cases: mobile hosts, missing scheme, trailing punctuation from pasted prose, `&t=`, Unicode handles, uppercase hosts, `www`-less hosts.

**Music or video mode** is picked by deterministic rules, and the user can override with a segmented control: music hosts (music.youtube.com, SoundCloud, Bandcamp, Mixcloud) → Music; YouTube items whose probe `categories` contains "Music", "Topic" channels and Releases tabs → Music; otherwise the last mode used for that host.

## 7. Presets — exact yt-dlp recipes

yt-dlp's ExtractAudio step copies the stream (no re-encode) when the source codec already matches the target, and re-encodes only when it doesn't. The music recipes, the always-added arguments, the templates and the tag rules were verified in a local test harness on yt-dlp 2026.10.26. The video recipes use yt-dlp's built-in `-t mp4` preset; verify playback on the Mac.

### Music presets (all also get §9 cover art and §10 tags)

| Preset | Arguments | Quality truth (badge) |
|---|---|---|
| **Best for Apple — M4A** (default) | `-f "ba[acodec^=mp4a]/ba[acodec^=mp3]/ba/b" -x --audio-format "mp3>mp3/m4a" --audio-quality 256K` | YouTube's AAC stream is remuxed: **No re-encode**. MP3 sources stay MP3 (no re-encode). Opus/Vorbis-only sources become AAC 256 kbps: **Converts**. Plays in Music, Finder, iPhone and DJ software. |
| **Original — best stream** | `-f "ba/b" -x --audio-format best` | Keeps the source codec (YouTube: Opus ~130–160 kbps in `.opus`): **No re-encode**. Highest fidelity, but Apple Music can't import `.opus`. |
| **MP3 — maximum compatibility** | `-f "ba[acodec^=mp3]/ba/b" -x --audio-format mp3 --audio-quality 0` (V0). Option: `--audio-quality 320K` (CBR, for CDJs) | Almost always **Converts** (lossy to lossy). Only for old players, cars, DJ gear. |
| **Lossless container — ALAC** | `-f "ba/b" -x --audio-format alac --postprocessor-args "ExtractAudio+ffmpeg_o:-c:a alac"` | Decodes the best stream into ALAC: **no further loss**, Apple-compatible, ~5–8× bigger. Variant: FLAC via `--audio-format flac`. |

Gotchas (verified):
- **yt-dlp 2026.10.26 bug:** `--audio-format alac` alone produces AAC, because yt-dlp drops its own `-acodec alac` option. The `--postprocessor-args` fix above produces real ALAC. Keep a regression test (`ffprobe` must report `alac`) so you notice when upstream fixes it, and offer to file an upstream issue.
- Never add `ExtractAudio` postprocessor args to the other presets: they also apply to stream-copy runs and would force a re-encode.
- If the probe shows a lossless source (flac/wav/alac/aiff), switch that item to the ALAC recipe so lossless stays lossless.
- With YouTube Premium cookies, higher-bitrate streams may be offered; the same selectors pick them up automatically **(verify)**.

### Video presets

| Preset | Arguments | Notes |
|---|---|---|
| **Plays on this Mac — MP4** (default) | `--merge-output-format mp4 --remux-video mp4 -S "vcodec:h264,lang,quality,res,fps,hdr:12,acodec:aac"` (identical to yt-dlp's `-t mp4`). If `VTIsHardwareDecodeSupported(kCMVideoCodecType_AV1)` is true (M3 and later), use `-S "vcodec:av01,lang,quality,res,fps,hdr:12,acodec:aac"` to unlock 1440p/4K without re-encoding **(verify the sort semantics with a real 4K video)**. | **No re-encode.** After download, check `AVURLAsset.isPlayable`; if false, tell the user and offer "Original". |
| **Original — best quality** | `-f "bv*+ba/b" --merge-output-format mkv` | **No re-encode.** VP9/AV1 + Opus in MKV; plays in IINA/VLC, not QuickTime. |
| Resolution cap (modifier) | prepend `res:1080` (or 720, 2160) to the `-S` list | |
| *(v1.1)* HEVC for older Macs | `--recode-video mp4 --postprocessor-args "VideoConvertor:-c:v hevc_videotoolbox -q:v 65 -tag:v hvc1 -c:a copy"` | **Converts** (hardware, fast). Only for 4K playback in QuickTime on M1/M2. |

### Arguments the app always adds (never shown as options)

```
--newline --progress --progress-delta 0.5 --color never
--progress-template "download:YTDLP_PROGRESS %(progress.{status,downloaded_bytes,total_bytes,total_bytes_estimate,speed,eta,fragment_index,fragment_count})j"
--progress-template "postprocess:YTDLP_PP %(progress.{status,postprocessor})j"
--print "before_dl:YTDLP_ITEM %(.{id,title,playlist_index,n_entries,webpage_url,duration,channel})j"
--print "after_move:YTDLP_DONE %(.{id,title,filepath,ext,acodec,vcodec,format_id,abr})j"
--ffmpeg-location <tools>/ffmpeg
--js-runtimes deno:<tools>/deno
-P "temp:~/Library/Caches/<bundle-id>/partial/<jobID>"
-P "<destination folder>"
-- <URL>
```

Notes:
- `--print` implies `--quiet`; `--progress` brings the progress lines back. Because of `--quiet`, yt-dlp's own "[ExtractAudio] Not converting audio…" message is **not** printed, so derive the quality badge from `YTDLP_DONE` instead: it reports the *source* `acodec` and the *final* `ext` (verified: `m4a` + `mp4a.40.2` = remux, `m4a` + `opus` = converted, `mp3` + `mp3` = kept).
- Don't pass `--no-warnings` (the error interpreter needs stderr). `--no-mtime`, `--no-abort-on-error` and `--no-embed-chapters` are already yt-dlp defaults.
- Finder's "Where from": the app writes `com.apple.metadata:kMDItemWhereFroms` (binary plist array with the source URL) itself after `YTDLP_DONE`, best effort. Don't use yt-dlp's `--xattrs`: on volumes without extended-attribute support it raises an error that fails the whole item, after the download (verified in yt-dlp's source).

### Filename templates

`.150B` truncates by UTF-8 bytes (safe with Japanese and other multi-byte titles, verified). yt-dlp already replaces `/ : " ?` with look-alike characters. `%(artist&{} - |)s` prints "Artist - " only when an artist was parsed (verified). `N` = digit count from the probe's item count, minimum 2 (write e.g. `03d`).

```
# Single            folder: <Music>
%(artist,uploader)s - %(title).150B.%(ext)s
#   → Grupo Raro - Noche de Luna (1974).m4a

# Playlist / album  folder: <Music>/<Playlist title>
%(playlist_index)0Nd - %(artist&{} - |)s%(title).150B.%(ext)s
#   → 07 - Grupo Raro - Noche de Luna (1974).m4a

# Channel archive   folder: <Music>/<Channel name>
%(n_entries+1-playlist_index)0Nd - %(artist&{} - |)s%(title).150B.%(ext)s
#   → 126 - Grupo Raro - Noche de Luna (1974).m4a
```

Options: append ` [%(id)s]`; prefix `%(upload_date>%Y-%m-%d)s`; custom template field with a live preview rendered from the first real probed item.

## 8. Channel archive and sync (signature feature)

Goal: "Download this entire channel in the best audio, with cover art, numbered consecutively. Later, just get what's new."

**Numbering (verified):**
- YouTube lists channel tabs newest-first, so `%(n_entries+1-playlist_index)` numbers the oldest upload 001. Use the same expression for `track_number` (§10).
- It needs the default non-lazy playlist and **no `--playlist-items`/`-I`**: with `-I`, `n_entries` becomes the subset size and numbering breaks (verified). Select subsets with `--match-filters` instead (by `id`, date, duration, title), which keeps the global numbering (verified). `--max-downloads N` also keeps it (verified).
- Playlists and albums use `%(playlist_index)` (curated order).

**Archive:** `--download-archive "<folder>/.cratedigger-archive.txt"`. Re-runs skip finished items, and the archive travels with the folder.

**Filters (Options sheet → `--match-filters`):** examples `duration>=60`, `title!*=?"#shorts"`, `upload_date>=20200101`, `id~='^(a|b|c)$'` for a hand-picked selection from the item picker. Date filters are applied after full extraction **(verify)**.

**Pace:** Fast = nothing; Balanced (default for > 50 items) = `--sleep-requests 1 --sleep-interval 3 --max-sleep-interval 8`; Gentle = `-t sleep` (= `--sleep-subtitles 5 --sleep-requests 0.75 --sleep-interval 10 --max-sleep-interval 20`).

**Subscriptions (sync):**
- Any channel or playlist job can become a Subscription: URL (tab), preset snapshot, folder, numbering mode, archive path, schedule (manual / every 6 h / daily), `nextNumber`, `initialSyncComplete`.
- The initial run is the archive job above. When it completes, store `nextNumber = highest number + 1` and `initialSyncComplete = true`.
- **Check for new uploads cheaply:** `yt-dlp --flat-playlist --lazy-playlist --download-archive <archive> --break-on-existing --print "%(.{id,title,url,duration})j" -- <url>`. It stops at the first archived item, leaving only the new IDs (newest-first) **(verify)**. Reverse them to oldest-first and enqueue each as a single-item job with an explicit number via literal templates: `-o "0215 - %(artist&{} - |)s%(title).150B.%(ext)s"` and `--parse-metadata "215:%(track_number)s"`, using the same archive. Numbers stay stable forever, even if the channel deletes old videos.
- Never use `--break-on-existing` before `initialSyncComplete`: an interrupted first run would stop at its first downloaded item and leave a gap.
- Checks run while the app is open (menu bar). Exponential backoff on 429/bot-check errors (1 h → 24 h). Notification: "3 new from Discos Viajantes".
- Subscriptions view: channel art, last check, new count, Check now, Open folder, Pause, Edit, Remove (keeps files). Import/export as JSON.

## 9. Cover art

Default for music: embed a square cover. Pipeline (verified end-to-end; square cover embedded in `.m4a` and `.opus`):

```
--embed-thumbnail --convert-thumbnails jpg
--exec "before_dl:'<path to app executable>' --cover --mode <auto|square> %(thumbnails.:.filepath)#q"
```

- The `before_dl` exec runs after yt-dlp has converted the thumbnail to JPG and before it embeds it (verified: Exec is always the last post-processor of its stage). `#q` passes each path as a separate shell-quoted argument; plain `q` quotes the whole list as one string and breaks (verified). Shell-quote the executable path.
- The hook edits the JPG in place; yt-dlp's EmbedThumbnail then embeds it into m4a/mp3/opus/flac. Mode "original" omits the hook entirely.
- The hook is the app's own executable in CLI mode: a custom `@main` checks for `--cover` before starting SwiftUI (no extra target). `cdctl cover` calls the same code. **It must always exit 0** (log failures to stderr) so a bad image never fails a download.
- `CoverProcessor` (CoreGraphics/Accelerate, no AI):
  1. Trim uniform borders: from each edge, drop rows/columns where ≥ 98 % of sampled pixels are within tolerance of the corner colour (black, white or solid bars, tolerant of JPEG noise).
  2. If the trimmed content is within 8 % of square, crop to a centred exact square.
  3. Otherwise look for a centred square with strong vertical edges at x = (w − h)/2 and x = (w + h)/2 across most of the height (the common "artwork on a blurred copy of itself" layout) and crop to it.
  4. Otherwise: `square` mode centre-crops; `auto` keeps the original.
  5. Never upscale. JPEG quality 0.92.
- Fixture tests with generated images: pillarbox, letterbox, both, blurred background, full-bleed photo, already square, tiny 120×90, 4:3 `hqdefault` with bars.
- Fallback if the hook ever misbehaves in a real run (centre square via FFmpeg): `--postprocessor-args "ThumbnailsConvertor+FFmpeg_o:-c:v mjpeg -qmin 1 -qscale:v 1 -vf crop=\"'if(gt(ih,iw),iw,ih)':'if(gt(iw,ih),ih,iw)'\""`.
- Option (Should): also save `cover.jpg` in album/channel folders.
- Video keeps 16:9 thumbnails; no hook.

## 10. Tags (metadata)

`--embed-metadata` plus these deterministic rules, in this order. Verified result on a test file: title, artist, album, album_artist, track, date, and comment = source URL.

```
--replace-in-metadata title "(?i)\s*[\(\[](?:official\s+(?:music\s+)?video|official\s+audio|audio|hq|hd|lyrics?|visuali[sz]er)[\)\]]" ""
--parse-metadata "title:(?P<artist>.+?)\s+[-–—]\s+(?P<title>.+)"
--parse-metadata ":(?P<meta_date>)"
--parse-metadata "title:[\(\[](?P<meta_date>(?:19|20)\d{2})[\)\]]"
--parse-metadata "%(release_year)s:(?P<meta_date>\d{4})"
--parse-metadata "%(n_entries+1-playlist_index)d:%(track_number)s"
--parse-metadata "%(channel)s:%(album)s"
--parse-metadata "%(channel)s:%(album_artist)s"
```

What each line does:
1. **Tidy titles** (option, default on): removes only junk tokens like "(Official Video)", "[HQ]", "(Lyrics)". Never removes years or labels.
2. **"Artist – Title" split**, only when the title matches (spaced hyphen, en or em dash). Otherwise artist falls back to the uploader.
3. **Year:** blank the default (yt-dlp would otherwise write the *upload* date, wrong for a 1974 record), take a bracketed year from the title such as "(1974)", and prefer the site's `release_year` when it exists.
4. **Track number:** chronological for channels (use `%(playlist_index)d` for playlists and albums; omit for singles; use the literal number for subscription jobs). `d`, not `s`, gives an integer (verified).
5. **Album:** channel archive → album and album artist = channel name, so Music shows the archive as one album sorted by track number. Playlists/albums → album = playlist title with YouTube tab suffixes (" - Videos", " - Releases") stripped, album artist = uploader. Singles → no album.

Also: the source URL lands in the comment tag automatically. Option: put the full video description in the comment instead (rare-record uploads often list label, year and catalogue number). Genre: leave yt-dlp's default; option to clear.

## 11. Engine and line protocol

Spawn with `Process`; read `standardOutput` and `standardError` line by line (`FileHandle.bytes.lines`); put the tools folder first in `PATH`. Parse these lines (verified real output):

```
YTDLP_ITEM {"id": "sample", "title": "sample"}
YTDLP_PROGRESS {"status": "downloading", "downloaded_bytes": 523264, "total_bytes": 1500000, "speed": 613924.779, "eta": 1}
YTDLP_PROGRESS {"status": "finished", "downloaded_bytes": 1500000, "total_bytes": 1500000, "speed": 612960.08}
YTDLP_PP {"status": "started", "postprocessor": "ExtractAudio"}
YTDLP_DONE {"id": "abc123XYZ00", "title": "Noche de Luna (1974)", "filepath": "/Users/…/126 - Grupo Raro - Noche de Luna (1974).m4a", "ext": "m4a", "acodec": "mp4a.40.2", "format_id": "140"}
```

- Keys may be missing: unknown size means use `total_bytes_estimate` or show an indeterminate bar.
- Everything else on stdout/stderr is log: keep the last 500 lines per job (viewable, with "Copy log").
- Per-item quality badge from `YTDLP_DONE`: source `acodec`/`vcodec` versus final `ext` tells you "No re-encode" or "Converted" (see §7 notes).
- Job states: queued → probing → downloading (n of N) → processing → done / failed / paused / cancelled. Item results inside playlist jobs: done, skipped (in archive), unavailable, failed + reason.
- `DownloadEngine` is an actor: parallel job limit, global speed limit (`--limit-rate`), `-N 4` concurrent fragments for video.

**Probe:**
- Single items: `yt-dlp -J --no-playlist -f <preset selector> -- URL`. This returns metadata **and** the format the preset would pick, which gives the exact badge (e.g. "No re-encode · AAC 129 kbps" or "Converts · Opus → AAC 256 kbps").
- Playlists and channels: `yt-dlp --flat-playlist -J -- URL` (title, channel, thumbnails, entries with id/title/duration). For very large channels, stream "Scanning… 340 found" with `--flat-playlist --lazy-playlist --print "%(.{id,title,duration,url})j"`.
- Cache probe results for 10 minutes.

## 12. Tool manager

Tools live in `~/Library/Application Support/Cratedigger/tools/` with a `manifest.json` (versions, SHA-256, install dates).

- **yt-dlp:** release assets `yt-dlp_macos` (one-file) and `yt-dlp_macos.zip` (unpacked; README says "no auto-update", which doesn't matter because the app updates it). Measure both once and keep the faster-starting one (the zip should avoid per-launch self-extraction) **(verify)**. Verify against `SHA2-256SUMS` from the same release. Channels: stable (default) or nightly (`yt-dlp/yt-dlp-nightly-builds`). Check for updates at launch at most once a day; auto-update on by default (YouTube breaks old versions often).
- **FFmpeg + FFprobe:** Martin Riedl's signed static arm64 builds: `https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/ffmpeg.zip` and `…/ffprobe.zip`. Verify with the `.sha256` file next to the resolved download URL.
- **Deno:** required for full YouTube support since yt-dlp 2025.11.12 (YouTube's JS challenges). yt-dlp's official executables already bundle the solver scripts (yt-dlp-ejs); they just need the runtime. Get `https://github.com/denoland/deno/releases/latest/download/deno-aarch64-apple-darwin.zip` and pass `--js-runtimes deno:<path>`.
- Option "Use Homebrew tools" (`/opt/homebrew/bin`) instead.
- After install, run `--version` for each tool. If a binary is killed (code signature), ad-hoc sign it (`codesign --force --sign - <file>`), clear `com.apple.quarantine` if present, and retry.
- First-run onboarding installs everything with one button and real progress (sizes from HTTP headers, not hard-coded). Settings ▸ Tools shows versions, Check for updates, Reinstall, Reveal in Finder, and the update channel.
- Download with `URLSession` (resumable); never block the UI.

## 13. Errors → plain-English fixes

`ErrorInterpreter` maps stderr lines to a friendly title, a one-sentence cause and an action button. Unit-test every row with real sample lines (collect them during smoke runs into `Fixtures/`).

| Pattern (case-insensitive) | Message | Action |
|---|---|---|
| `Sign in to confirm you.re not a bot` | YouTube wants proof you're human (too many requests from this network). | Retry later with Gentle pace, or turn on browser cookies |
| `HTTP Error 429`, `Too Many Requests` | YouTube is rate-limiting you. | Auto-pause the job 30 min; switch to Gentle |
| `No supported JavaScript runtime`, `challenge solving failed`, `Signature solving failed` | The YouTube helper (Deno) is missing or broken. | Reinstall Deno |
| `HTTP Error 403`, `Unable to extract`, `Precondition check failed` | yt-dlp is probably outdated. | Update yt-dlp (one click), retry; offer nightly |
| `Requested format is not available` | That quality isn't offered for this item. | Retry once with a relaxed selector (append `/b`) |
| `Private video`, `Video unavailable`, `has been removed`, `account … terminated` | Unavailable: skipped. | (counted as skipped) |
| `members-only`, `Join this channel` | Members-only video. | Needs cookies from an account with membership |
| `confirm your age`, `age-restricted`, `inappropriate for some users` | Age-restricted. | Use browser cookies |
| `Premieres in`, `This live event will begin` | Not released yet. | Skip; subscriptions retry later |
| `ffmpeg not found`, `ffprobe` missing | A processing tool is missing. | Reinstall tools |
| `No space left on device` | The disk is full. | Open Storage settings |
| `Permission denied`, `Operation not permitted` | Can't write to that folder. | Choose another folder |
| `Unsupported URL` | yt-dlp doesn't support this site. | — |
| anything else | the last `ERROR:` line verbatim | Copy log / Copy command |

**Cookies** (Settings ▸ Network): None (default) / from a browser / `cookies.txt`. Firefox works without prompts; Chrome-family browsers ask for Keychain access; Safari needs Full Disk Access for the app. Show this warning: "Using your main Google account for very large downloads can get it flagged; a secondary account is safer."

## 14. UI and Liquid Glass

**General rules**
- Follow Apple's macOS 26/27 Human Interface Guidelines. Let system components (toolbar, sidebar, sheets, menus, standard controls) provide Liquid Glass automatically.
- Use custom glass only for the app's own floating controls: `glassEffect(_:in:)`, group neighbours in a `GlassEffectContainer` (glass can't sample glass), morph between states with `glassEffectID(_:in:)` and a `@Namespace`, buttons with `.buttonStyle(.glass)` / `.buttonStyle(.glassProminent)`.
- Never put glass on content (lists, cards of content) and never stack glass on glass. The system handles Reduce Transparency and Reduce Motion.
- SF Symbols everywhere; system accent colour; light and dark both first-class; system fonts; `.monospacedDigit()` for changing numbers.

**Main window** (single `Window`, minimum 900×600, remembers its frame)
- `NavigationSplitView` sidebar: **Downloads** (badge = active count), **Library**, **Subscriptions**. Settings via ⌘, in its own scene.
- **Downloads view**
  - Hero **smart field** at the top: a large capsule with `glassEffect(.regular.interactive(), in: .capsule)`, placeholder "Paste a link — song, video, playlist, channel… or several". ⌘V anywhere in the window pastes into it; it accepts drag and drop (URLs, text, `.webloc`). Return starts the download with the current preset.
  - When a link is recognised, a **detection card** slides in below it (regular material, not glass): thumbnail (square for music), title, channel, kind chip ("YouTube channel · 1,284 videos"), duration or size estimate, and the quality badge for the chosen preset ("No re-encode ✓" in green or "Converts" in orange).
  - **Action cluster** (`GlassEffectContainer`, morphing in from the field via `glassEffectID`): Music/Video segmented control, preset picker, destination folder pill, Options button, and the prominent **Download** button.
  - **Options sheet** (only when asked): numbering (none / playlist order / chronological / upload date), cover (auto / square / original), tags (tidy titles, year from title, album from channel), filters (date range, min/max duration, title contains/excludes), item picker (checkbox list from the probe with Select all / None / Newest N), subtitles (video), SponsorBlock (remove `music_offtopic` for music; mark chapters for video), pace, "Extra yt-dlp arguments" (split shell-style, never executed through a shell; warn that `--exec` runs commands), and **Copy command**.
  - **Queue** below: rows with thumbnail, title, "Downloading 3 of 128 · 4.2 MB/s · 2 min left", a thin progress bar and a status chip. Hover shows pause/resume, cancel, reveal in Finder. Context menu: copy URL, copy command, show log, retry failed items, open folder. Sections: Active, Queued, Finished today (collapsible).
  - Empty state: a large SF Symbol, one line of text, and example chips such as "Try a channel URL".
- **Library:** table of finished items (title, artist, kind, format, size, date, folder) with search and sort, Quick Look on Space, reveal, re-download with another preset, remove from list (and optionally move to Trash, with confirmation).
- **Subscriptions:** see §8.

**Menu bar** (`MenuBarExtra` with `.menuBarExtraStyle(.window)`, about 360 pt wide)
- Icon: `arrow.down.circle` as a template image; while active, a progress ring for overall progress (a drawn template image is the safe choice). It can be hidden in Settings.
- Top: **clipboard card**. Use the pasteboard *detection* APIs (`NSPasteboard` detect methods / `probableWebURL`, macOS 15.4+) so nothing is read until the user clicks; this avoids macOS pasteboard-privacy alerts. Shows "Link in clipboard → Download as M4A ▾" (preset menu) or a small paste field.
- Middle: up to 5 active jobs with mini progress and pause/cancel; "3 queued".
- Bottom row: Open Cratedigger · Pause all / Resume all · Settings · Quit.
- **Global hotkey** (default ⌥⌘D, configurable): download the clipboard link with the default preset and confirm with a notification.
- "Keep running in the menu bar when the window closes" (default on). The Dock icon shows only while a window is open (switch activation policy between regular and accessory).

**Settings** (tabs): General (launch at login via `SMAppService`, menu bar, hotkey, notifications) · Music (default preset, folder, filename template with live preview, numbering, cover, tags, Apple Music hand-off) · Video (preset, folder, resolution cap, subtitle languages, embed chapters, SponsorBlock) · Network (parallel jobs, speed limit, pace, proxy, cookies) · Tools (§12) · Advanced (extra arguments, temp folder, keep partial files, reset, open logs).

**Dock:** badge with the active count; a progress bar in the Dock tile during downloads (custom `NSDockTile` content view).

**Notifications:** job finished or failed (grouped), new subscription items; actions "Show in Finder" and "Retry". Ask for permission after the first finished download, not at launch.

**Apple Music hand-off** (option, off by default; m4a/mp3/alac only): copy finished files into the Music app's "Automatically Add to Music" folder (resolve its real path inside `~/Music/Music/Media.localized/`); Music moves them from there. Keep the original in the archive folder.

**App icon:** a tasteful glyph (a record crate, or an arrow into a crate) on a deep gradient. Build it as an Icon Composer `.icon` if you can produce one reliably; otherwise a 1024 px PNG set in the asset catalog that respects the macOS 26 icon grid. The user may refine it later.

**Polish:** full keyboard navigation, VoiceOver labels on every icon-only control, `.help()` tooltips, no layout jumps (reserve space), `withAnimation(.snappy)`, throttled progress text, String Catalog for localisation (English now, ready for German).

## 15. Scope

**Must (v1.0, this session)**
1. Tool manager and onboarding (§12)
2. Smart field: paste, drop, multi-link, classifier (§6), probe and detection card
3. Presets and `ArgumentBuilder` with golden tests (§7)
4. Queue engine with the line protocol, pause/resume/cancel, parallel jobs, logs, Copy command (§5, §11)
5. Channel archive mode: chronological numbering, archive file, filters, item picker (§8)
6. Cover hook (§9) and tag rules (§10)
7. Error interpreter (§13)
8. Menu bar extra with clipboard card and global hotkey (§14)
9. Library/history, Settings, notifications, Dock badge, keep-awake
10. README with screenshots, LICENSE, CHANGELOG, CLAUDE.md; GitHub repo (after asking)

**Should (v1.1, if time remains, in this order)**
1. Subscriptions with scheduled sync (§8)
2. Split full-album uploads into tracks by chapters: `--split-chapters -o "chapter:%(title)s/%(section_number)02d - %(section_title)s.%(ext)s"`; check that split files get title = section title, track = section number, album = video title, and the cover **(verify)**
3. YouTube search from the smart field (`ytsearch20:`)
4. URL scheme `cratedigger://add?url=…&preset=…`, a bookmarklet, a Services menu item "Download with Cratedigger", and App Intents (Shortcuts and Spotlight)
5. Apple Music hand-off
6. Clip download (`--download-sections "*1:00-2:30"`) with a time-range control
7. HEVC preset, Sparkle self-update, CI release workflow

**Won't (by design):** AI of any kind; a built-in player or browser; a raw format grid as the main UI (at most an "Choose exact format…" sheet inside Options); aria2c; username/password login; DRM; telemetry; Electron or web views; a Safari extension (the URL scheme and bookmarklet cover it).

## 16. Milestones, verification and definition of done

| Milestone | Content | Proof |
|---|---|---|
| **M0 Setup** | Phase 0, git repo, project file (§4), package skeleton, scripts, CLAUDE.md, PLAN.md | `scripts/build.sh` and `scripts/test.sh` green |
| **M1 Kit core** | LinkExtractor/URLNormalizer/URLClassifier, ArgumentBuilder, LineProtocolParser, ErrorInterpreter, CoverProcessor | ≥ 120 unit tests green, golden tests for every preset × kind |
| **M2 Tools** | ToolManager install/verify/update, onboarding UI | Fresh tools folder → all three installed; versions print from inside the app and `cdctl` |
| **M3 Engine** | JobRunner, DownloadEngine, ProbeService, `cdctl` | smoke scenarios 1–6 pass via `cdctl` |
| **M4 Main window** | Smart field, detection card, presets, Options, queue, Library | Screenshots reviewed against §14 |
| **M5 System** | Menu bar, hotkey, notifications, Dock badge and progress, keep-awake | Screenshots + manual checklist |
| **M6 Polish** | Liquid Glass review, accessibility, empty/error states, performance (idle CPU ≈ 0 %, memory < 150 MB with 1,000 history items) | Before/after screenshots |
| **M7 Docs & release** | README (features, screenshots, install, "Open Anyway", build from source, credits to yt-dlp/FFmpeg/Deno, legal note), CHANGELOG, LICENSE, `scripts/release.sh` builds a Release `.app` and zips it | Ask user → create repo, push, create release v1.0.0 |
| **M8+** | Should items in order | per item |

**Smoke scenarios** (`scripts/smoke.sh`, real network; URLs come from the user's own cheatsheet; total under 10 minutes):
1. `https://www.youtube.com/watch?v=BHcfpV8vUZU` → M4A: `YTDLP_DONE` shows source `acodec` `mp4a.*` and `ext` `m4a` (remux, no re-encode); `ffprobe` shows an `attached_pic` stream with width == height; tags title/artist/comment present.
2. Same URL → Original: `.opus` with embedded cover.
3. Same URL → MP3: `.mp3` V0 with cover.
4. `https://www.youtube.com/@discodelicdiscosviajantes6959/videos` → channel archive with `--max-downloads 3`: three files whose numbers are the global chronological numbers (the newest uploads get the highest numbers); archive file has 3 lines; a re-run downloads 0 new items.
5. `https://www.youtube.com/watch?v=jHz9qwFClh4` → Plays on this Mac (MP4): `AVURLAsset.isPlayable` is true.
6. A nonsense URL → friendly error from the interpreter.

If a URL has vanished or is blocked, ask the user for a replacement rather than skipping the scenario. Print `SMOKE OK` only when all pass.

**Definition of done** (also the `/goal` condition):
- `scripts/build.sh` builds Release with 0 errors and 0 warnings.
- `scripts/test.sh` passes (≥ 120 tests).
- `scripts/smoke.sh` prints `SMOKE OK`.
- `docs/screenshots/` has: main window empty, a channel detected, queue running, menu bar panel, Settings; reviewed against §14.
- Every Must item is ticked in `docs/PLAN.md` with evidence.
- README complete; repo pushed after the user approved.

## 17. Repo and GitHub

- `.gitignore`: Xcode, SwiftPM, DerivedData, build output, the tools folder. Never commit downloaded binaries or media.
- One commit or more per milestone, conventional commit messages.
- With the user's OK: `gh repo create cratedigger --public --source=. --remote=origin --push` (propose name, description and visibility first).
- Release, with the user's OK: `gh release create v1.0.0 build/Cratedigger.zip --notes-file CHANGELOG.md`.
- CI (`.github/workflows/ci.yml`): build and unit tests on the newest GitHub-hosted macOS runner image that ships Xcode 27 (check the runner-images list; don't guess the label).
- README legal note: for content you have the right to download; respect the sites' terms; credits and licences for yt-dlp (Unlicense), FFmpeg (LGPL/GPL builds, downloaded at runtime, not bundled) and Deno (MIT).

---

## Appendix A — Kickoff (paste into Claude Code)

**Message 1:**

```
Read SPEC.md completely before doing anything. Build Cratedigger as specified there (§0 explains when real behaviour overrides the brief). I'm not a programmer: keep explanations short and plain.
1) Do Phase 0 (§3) and tell me in ONE list anything I must install or approve.
2) Write docs/PLAN.md: milestones M0–M8 from §16 with checkboxes, the file list, and the main risks.
3) Ask me at most 3 blocking questions in one batch, then start M0 and keep going milestone by milestone without waiting for me (build, test, smoke, commit, tick PLAN.md, 3-line status after each).
Always ask me before: creating the GitHub repo, any git push, publishing a release, or deleting anything outside this folder.
```

**Message 2** (after you've answered its questions):

```
/goal Every Must item in SPEC.md §15 is implemented and ticked in docs/PLAN.md with evidence; scripts/build.sh exits 0 with zero warnings; scripts/test.sh passes; scripts/smoke.sh prints SMOKE OK; the screenshots listed in §16 exist in docs/screenshots and match §14; README.md is complete. Show the command output as proof. Ask me before any git push or GitHub action. Stop after 200 turns.
```

## Appendix B — Golden example: channel archive, Best for Apple (M4A)

What `ArgumentBuilder` should produce for `https://www.youtube.com/@discodelicdiscosviajantes6959/videos` with the default music preset, cover mode auto, tidy titles on, Balanced pace, and a probe that found 214 items (so N = 3). Shown shell-style for readability; the app passes an argv array.

```
yt-dlp \
  --newline --progress --progress-delta 0.5 --color never \
  --progress-template "download:YTDLP_PROGRESS %(progress.{status,downloaded_bytes,total_bytes,total_bytes_estimate,speed,eta,fragment_index,fragment_count})j" \
  --progress-template "postprocess:YTDLP_PP %(progress.{status,postprocessor})j" \
  --print "before_dl:YTDLP_ITEM %(.{id,title,playlist_index,n_entries,webpage_url,duration,channel})j" \
  --print "after_move:YTDLP_DONE %(.{id,title,filepath,ext,acodec,vcodec,format_id,abr})j" \
  --ffmpeg-location "$TOOLS/ffmpeg" --js-runtimes "deno:$TOOLS/deno" \
  -P "temp:$HOME/Library/Caches/io.github.USER.cratedigger/partial/JOB_ID" \
  -P "$HOME/Music/Cratedigger/Discos Viajantes" \
  -o "%(n_entries+1-playlist_index)03d - %(artist&{} - |)s%(title).150B.%(ext)s" \
  --download-archive "$HOME/Music/Cratedigger/Discos Viajantes/.cratedigger-archive.txt" \
  -f "ba[acodec^=mp4a]/ba[acodec^=mp3]/ba/b" -x --audio-format "mp3>mp3/m4a" --audio-quality 256K \
  --embed-thumbnail --convert-thumbnails jpg \
  --exec "before_dl:'/Applications/Cratedigger.app/Contents/MacOS/Cratedigger' --cover --mode auto %(thumbnails.:.filepath)#q" \
  --embed-metadata \
  --replace-in-metadata title "(?i)\s*[\(\[](?:official\s+(?:music\s+)?video|official\s+audio|audio|hq|hd|lyrics?|visuali[sz]er)[\)\]]" "" \
  --parse-metadata "title:(?P<artist>.+?)\s+[-–—]\s+(?P<title>.+)" \
  --parse-metadata ":(?P<meta_date>)" \
  --parse-metadata "title:[\(\[](?P<meta_date>(?:19|20)\d{2})[\)\]]" \
  --parse-metadata "%(release_year)s:(?P<meta_date>\d{4})" \
  --parse-metadata "%(n_entries+1-playlist_index)d:%(track_number)s" \
  --parse-metadata "%(channel)s:%(album)s" \
  --parse-metadata "%(channel)s:%(album_artist)s" \
  --sleep-requests 1 --sleep-interval 3 --max-sleep-interval 8 \
  -- "https://www.youtube.com/@discodelicdiscosviajantes6959/videos"
```

Expected result for one upload (this argument set was run end-to-end in the brief's test harness, with local stand-ins for the URL, the tools and the cover hook): `126 - Grupo Raro - Noche de Luna (1974).m4a` — AAC stream copied (no re-encode), square cover embedded, tags: title "Noche de Luna (1974)", artist "Grupo Raro", album and album artist "Discos Viajantes", track 126, year 1974, comment = video URL, and one line `youtube <id>` in the archive file. The app then sets Finder's "Where from".

## Appendix C — What we took from other apps (research, Nov 2026)

| App | Idea worth taking | Where it lands |
|---|---|---|
| Downie (Mac, paid) | "None / as-is" post-processing as the default; queue; polished preferences | Principle 1, presets, Settings |
| Parabolic and Macabolic (open source; Macabolic is a native SwiftUI port) | Concurrent downloads, preferred codecs, SponsorBlock, playlists | Engine, presets, Options |
| Stacher | Several saved configurations you switch quickly; subscriptions with import/export; installs and updates yt-dlp itself | Presets, Subscriptions, Tool manager |
| Seal and YTDLnis (Android) | Custom command templates, editing each playlist item, cutting clips, backup/restore | Extra args, item picker, clip download (Should), preset export |
| Tartube, MediaHuman, 4K YouTube to MP3 | Channel subscriptions that fetch only new uploads, clipboard auto-add, add to the music library | Subscriptions, clipboard card, Apple Music hand-off |
| Pulltube | Trim before download | Clip download (Should) |
| The gap none of them fill | Crate-digger-grade channel archiving (stable numbering, square covers, clean tags, incremental sync) in a truly native Liquid Glass app | Cratedigger's reason to exist |
