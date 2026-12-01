# Cratedigger — notes for Claude Code

Scope: `SPEC.md` · progress and decisions: `docs/PLAN.md`. The user is not a programmer: short, plain status updates.

## Commands
- Build (clean Release, fails on any error or warning): `scripts/build.sh` · Debug: `scripts/build.sh Debug` · faster: `INCREMENTAL=1 scripts/build.sh Debug`
- Tests (Swift Testing, `Packages/CratediggerKit`): `scripts/test.sh` · one suite: `scripts/test.sh --filter URLClassifier` · enforce count: `MIN_TESTS=120 scripts/test.sh`
- Golden argument files (`Tests/…/Fixtures/Golden/`): after an intended recipe change `CRATEDIGGER_RECORD=1 scripts/test.sh --filter Golden`, review the diff, rerun normally.
- Run the Debug app with a test home (`build/home-run`): `scripts/run.sh [app arguments]` · with another one: run `build/Debug.noindex/Build/Products/Debug/Cratedigger.app/Contents/MacOS/Cratedigger` directly with `CRATEDIGGER_HOME=…` (DEBUG flags, see `App/System/DemoOptions.swift`: `--demo-auto-install`, `--demo-open-settings`, `--demo-settings-tab <tab>`, `--demo-paste <text>`, `--demo-mode music|video`, `--demo-download`, `--demo-max <n>`, `--demo-tab <section>`, `--demo-panel`, `--demo-clipboard-link`, `--demo-quit-yes`, `--demo-notifications`, `--demo-appearance light|dark`, `--demo-options`; any of them makes the windows look active without taking the keyboard)
- Tools from the command line: `cdctl tools install|versions|updates|sizes` (honours `CRATEDIGGER_HOME`)
- Smoke tests (real network): `scripts/smoke.sh` → must print `SMOKE OK`
- Screenshots: `scripts/screenshots.sh [names…]` → `docs/screenshots/` (real network, test home `build/home-shots` with tools copied from the smoke home; captures only our windows via `build/bin/winid` + `screencapture -l`). Review every image after a UI change.
- String Catalogs (after changing visible texts): `scripts/strings.sh` (clean Debug build, then syncs app and kit catalogs). Check layouts with `-NSDoubleLocalizedStrings YES`.
- App icon: `App/Resources/AppIcon.icon` (Icon Composer). Preview: `"/Applications/Xcode.app/Contents/Applications/Icon Composer.app/Contents/Executables/ictool" App/Resources/AppIcon.icon --export-image --output-file x.png --platform macOS --rendition Default --width 512 --height 512 --scale 1`
- Release zip: `scripts/release.sh` (tests, own build folder `build/Release.noindex`, verifies and starts the unpacked app) → `build/Cratedigger.zip`, and prints the two lines for Homebrew
- Homebrew: `printmoney/tap/cratedigger` is `Casks/cratedigger.rb` in the user's public tap `printMoney/homebrew-tap` (shared with other apps). After publishing a release, put the printed `version` and `sha256` of exactly that zip there (own push, ask first).

## Project file (Xcode 27.2 JSON format)
- `Cratedigger.xcodeproj/project.xcproj`, edited with `xcrun xcodeproj …` (`init`, `setting set`, `target`, `group`, `pkg`). After a hand edit run `xcrun xcprojformatter --update Cratedigger.xcodeproj`.
- `App/` is a synchronized folder: new files are picked up automatically. `Resources/Info.plist` is excluded via `membership-exceptions`.
- `xcodeproj setting set KEY VALUE --target Cratedigger --config Debug`: put options before `--`, values starting with `-` after it.
- Schemes are auto-created by Xcode (Cratedigger, CratediggerKit, cdctl).

## Conventions
- Visible texts: SwiftUI literals, or `localized("…")` (one in the app, one in the kit) for plain Strings; counts as `n == 1 ? localized("1 file") : localized("\(n) files")`. Parameters that take literals are `LocalizedStringKey`.
- Text in orange or green uses `.caution` / `.good` (readable in light mode); plain `.orange` / `.green` only for symbols.
- All logic lives in `CratediggerKit` (no SwiftUI/AppKit); the app target is thin SwiftUI with default MainActor isolation.
- Swift 6 strict concurrency; Sendable value types cross actor boundaries.
- Processes: argv arrays only, never `sh -c`; always `--` before URLs passed to yt-dlp; accept only http(s) and `ytsearch`.
- The project path contains a space (`yt-dlp UI`): quote every path.
- Product name: `AppInfo.name` (+ PRODUCT_NAME / PRODUCT_BUNDLE_IDENTIFIER build settings).
- Tests and smoke runs set `CRATEDIGGER_HOME` so nothing touches the user's real folders; app preferences go through `UserDefaults.app` (then a plist inside that home), never `.standard`.

## Gotchas
- zsh does not word-split `$VARS`; run multi-argument loops with `bash -c`.
- `appintentsmetadataprocessor … Metadata extraction skipped` is a log line, not a warning (Xcode's count stays 0). `LM_FILTER_WARNINGS=YES` is set; remove it when App Intents are added.
- martin-riedl.de sometimes answers `HEAD` with 404: use `GET` to learn download sizes.
- With `--print`, yt-dlp writes ITEM/PROGRESS/DONE to stdout but PP lines, warnings and errors to stderr: read both pipes. Archive skips print nothing.
- Offline yt-dlp experiments: `--enable-file-urls` with `file://` media, or `--load-info-json` (playlist fields are dropped there). `cdctl --cover` stands in for the app as the cover hook.
- Don't read process output with `FileHandle.bytes`: one quiet pipe stalled every other job's reader. `JobRunner.LineReader` (readability handler) is the way.
- A stopped conversion leaves half an MP3/FLAC/MP4 next to its source, and yt-dlp takes it for finished: `Placement.removeUnfinishedConversions` deletes the younger twin before every run. Half copies to another disk: `removeTornCopies`.
- A file is replaced only if it still is the one that was asked about (`FileStamp`), once, and goes to the Trash (`EngineSettings.trashesReplacedFiles`, off in test homes).
- yt-dlp never sees final file names: every run writes `Name ~1A2B3C4D-<id>.ext` and `Placement` moves the finished file to a free name (or over the one file it replaces). Left to itself yt-dlp takes files that were there before for its own, and converts or deletes them. The marked `-o` comes last, so one in the extra arguments can't switch this off. Only jobs with `--exec` keep yt-dlp's names.
- Whether a list ran to its end only `YTDLP_LIST` tells (`--print playlist:`; albums inside a Releases tab print theirs, too), never the exit code. yt-dlp crashes without an `ERROR:` line when it can't write a cover (name too long, disk full): the traceback's last line has the reason.
- APFS limits file names to 255 letters, some network disks to 255 bytes. Titles are cut at 150 bytes, artists aren't.
- `flock` on `instance.lock` keeps two copies out of one home: a Debug build without `CRATEDIGGER_HOME` ends at once while the user's app runs.
- Sheets and alerts block Quit and log-out unless `preventsApplicationTerminationWhenModal` is off (AppDelegate does that for all sheets).
- yt-dlp lives in `tools/yt-dlp-versions/<version>/` behind the `tools/yt-dlp` symlink; spawn it via `resolvingSymlinksInPath()` so updates can't kill running jobs.
- Smoke runs (`scripts/smoke.sh`, ~90 s, 37 checks) use `build/smoke-home` and install pending tool updates first (YouTube changes break older yt-dlp); scenario 4's channel can be overridden with `SMOKE_CHANNEL_URL`. A failing scenario's full yt-dlp output is in `build/smoke-home/Logs/`.
- Settings/sheet screenshots: `screencapture -l <id>` of a sheet captures the parent window with the sheet; find ids with `build/bin/winid Cratedigger`.
- A `Form` row's label takes the TextField's font: for a monospaced field use `LabeledContent("Label") { TextField(…).labelsHidden().font(.body.monospaced()) }`.
- `.quickLookPreview($item, in: items)` crashes when `items` doesn't contain `item`.
- Checking real menus and buttons without Accessibility rights: in a throwaway copy of the project (`build/…`), add a DEBUG hook that calls `NSTableView.menu(for:)` + `performActionForItem` for context menus and posts mouse `NSEvent`s at window points for SwiftUI buttons. Install signal handlers there: the crash dialog's Reopen button starts the app with the user's real folders.
- Quitting (`applicationShouldTerminate` → `.terminateLater`): never wait for main-actor tasks there, the main thread is waiting too; work off-main and answer with `CFRunLoopPerformBlock`.
- Closing a window dismisses its sheets through their `isPresented` binding: never let one flag mean both "needed" and "on screen" (the welcome screen didn't come back).
- Builds: Release in `build/DerivedData` (the copy the user runs: `build.sh` refuses to replace it while it is open), Debug in `build/Debug.noindex` (hidden from Spotlight), the published zip from `build/Release.noindex`. Release builds are stripped (`DEPLOYMENT_POSTPROCESSING`), or they carry home-folder paths. Throwaway copies of the project go into the scratchpad, not into `build/`.
- The app can list its own windows with the Accessibility API (`AXUIElementCreateApplication(getpid())`, on the main thread, no permission needed): that is how unnamed controls, row actions and layout gaps were checked, from a throwaway copy.
- A bar over a `List` needs `.scrollEdgeEffectStyle(.hard, for: .top)`; hiding the toolbar background switches the edge effect off and rows shine through. Check it in an active window.
- `NSApp.applicationIconImage` can be a placeholder: draw `NSImage(named: "AppIcon")`.
- SwiftUI's `MenuBarExtra` status item can't be clicked from code (macOS 27): `--demo-panel` shows the same view in a window.
- Test homes register no global hotkey and post no notifications.
- Testing the cask: a Homebrew of its own in the scratchpad (clone of `Homebrew/brew`; own `HOME`, `XDG_CONFIG_HOME`, `HOMEBREW_CACHE`, `HOMEBREW_TEMP`), `install --cask --appdir=…`, and another `uninstall quit:` id in the test copy of the tap: the real one quits the user's open app. Never run `--zap`.
- Swift Testing: no `#require` inside another `#require` (macro recursion error); the test count is per test function, not per parameterized case.
