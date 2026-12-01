<p align="center">
  <img src="docs/screenshots/app-icon.png" width="128" alt="Cratedigger app icon">
</p>

<h1 align="center">Cratedigger</h1>

<p align="center">A native Mac app for <a href="https://github.com/yt-dlp/yt-dlp">yt-dlp</a>, built for crate diggers.<br>
Paste a link, see exactly what you will get, download it without losing quality.</p>

<picture>
  <source media="(prefers-color-scheme: light)" srcset="docs/screenshots/channel-detected-light.png">
  <img src="docs/screenshots/channel-detected.png" alt="A YouTube channel recognised: 243 tracks, about 4 GB, no re-encode">
</picture>

## What it does

- **Paste anything.** A song, a video, a playlist, an album, a whole channel, or several links at once. The app recognises the link and shows what you will get before you download.
- **Quality first.** Music is saved as M4A and video as MP4 that plays on your Mac, without re-encoding whenever the site offers a matching stream. MP3, the original stream (often Opus) and lossless containers (ALAC or FLAC, which cannot add quality the source never had) are one click away. A badge says "No re-encode" or "Converts".
- **Channel archive.** Square cover art, tidy tags, and numbers that go from oldest to newest and don't shift. Running the same channel again fetches only what is new.
- **Options when you want them.** Pick single items, filter by date, length or title, choose subtitles and resolution, skip sponsor segments, add your own yt-dlp arguments, or copy the exact command line.
- **Queue.** Parallel downloads, pause, resume, retry, a log for every job, and plain-English explanations of errors.
- **Library.** Everything you downloaded: search, Quick Look, show in Finder, download again in another format.
- **Menu bar.** Download the link in your clipboard from the menu bar or with a global shortcut, and watch progress. Notifications and a Dock badge tell you when things are done.
- **Looks after itself.** Installs and updates the helper tools it needs.

| Queue | Menu bar |
|---|---|
| ![A channel download running](docs/screenshots/queue-running.png) | <img src="docs/screenshots/menu-bar-panel.png" width="360" alt="Menu bar panel with a link in the clipboard and a running download"> |

| Library | Settings |
|---|---|
| ![The Library](docs/screenshots/library.png) | <img src="docs/screenshots/settings.png" width="360" alt="Music settings with a preview of the file names"> |

## Requirements

- macOS 26 or later
- A Mac with Apple silicon
- An internet connection

## Install

**With [Homebrew](https://brew.sh):**

```bash
brew install --cask printmoney/tap/cratedigger
```

Later, `brew upgrade --cask cratedigger` updates it and `brew uninstall --cask cratedigger` removes it. Add `--zap` when uninstalling to also move its settings, history and helper tools to the Trash; your music and videos stay.

**Without Homebrew:** download `Cratedigger.zip` from the [Releases page](https://github.com/printMoney/cratedigger/releases), double-click it and drag **Cratedigger** into your **Applications** folder.

### Let macOS open it

The app is **not notarised** by Apple (that needs a paid developer account), so macOS blocks it the first time, however you installed it:

1. Open **Cratedigger** and click **Done** in the message.
2. Open **System Settings ▸ Privacy & Security**, scroll down to **Security**, and click **Open Anyway** next to the line about Cratedigger.
3. Confirm with your password or Touch ID. From then on it opens like any other app. macOS may ask again after an update.

Only do this for a copy you installed in one of these two ways, or built yourself.

## First launch

A welcome screen offers to install the helper tools: **yt-dlp**, **FFmpeg**, **FFprobe** and **Deno** (about 140 MB to download). Each download is checked against the publisher's SHA-256 checksum. They are kept in `~/Library/Application Support/Cratedigger/tools` and don't touch anything else on your Mac. If you already have them from Homebrew, you can use those instead.

When it starts, the app looks for newer versions at most once a day. Sites change often, so keep yt-dlp up to date. You can control this in **Settings ▸ Tools**.

Downloads go to `~/Music/Cratedigger` and `~/Movies/Cratedigger` unless you choose other folders.

## Keyboard shortcuts

| Shortcut | Action |
|---|---|
| ⌘L | Go to the link field |
| ⌘V | Paste a link (anywhere in the main window) |
| ⌥⌘V | Download the link in the clipboard |
| ⌃⌥⌘D | The same from any app. It is ⌥⌘D instead if macOS isn't using that; change it in Settings ▸ General |
| ⌘1 / ⌘2 / ⌘3 | Downloads, Library, Subscriptions |
| ⌘F | Search the Library |
| Space | Queue: pause or resume · Library: Quick Look |
| ⌫ | Remove the selected entries (asks before anything goes to the Trash) |
| ⌥⌘P / ⌥⌘R | Pause / resume the selected downloads |
| ⌘R | Retry |
| ⌘. | Cancel |
| ⇧⌘R | Show in Finder |
| ⇧⌘C | Copy link |
| ⌥⌘L | Show the log |
| ⌘, | Settings |

## Known limits

- If you add your own `--exec` to the extra arguments, that job keeps **yt-dlp's file names**, and Cratedigger's protection against overwriting or converting existing files doesn't apply to it.
- **Subscriptions** (keeping channels in sync on a schedule) come later. The sidebar entry is a placeholder. Until then, paste the channel again: only new items are downloaded.
- The app is in English only, and it is not notarised.
- It does not remove DRM and has no username/password sign-in.

## Build from source

You need Xcode 27 or later.

```bash
git clone https://github.com/printMoney/cratedigger.git
```

```bash
cd cratedigger
```

| Command | What it does |
|---|---|
| `scripts/build.sh` | Clean Release build; fails on any error or warning |
| `scripts/test.sh` | Unit tests |
| `scripts/smoke.sh` | Real downloads from the internet, about 90 seconds; uses its own test folder |
| `scripts/release.sh` | Tests, builds, zips to `build/Cratedigger.zip` and checks the zip |

The logic lives in the Swift package `Packages/CratediggerKit`; the app target is a thin SwiftUI layer. `SPEC.md` is the build brief and `docs/PLAN.md` records the decisions.

## Privacy

No telemetry, no analytics, no accounts. Your settings, download list and logs stay on your Mac.

The app and the tools it runs connect to:

| Server | Why |
|---|---|
| The sites you paste links from, including the servers that host their videos and pictures | Looking up and downloading what you asked for |
| `github.com` and GitHub's download servers | Installing and updating yt-dlp and Deno |
| `ffmpeg.martin-riedl.de` | Installing and updating FFmpeg and FFprobe |
| `sponsor.ajay.app` ([SponsorBlock](https://sponsor.ajay.app)) | Only if you switch SponsorBlock on |

If you set a proxy, downloads go through it. Browser cookies are read only if you choose a browser in **Settings ▸ Network**; using them with your main account can get that account restricted by the site.

## Credits

Cratedigger is a front end. The real work is done by these projects, downloaded at runtime and **not bundled** with the app:

- [yt-dlp](https://github.com/yt-dlp/yt-dlp) (Unlicense; its release builds include third-party code under other licences)
- [FFmpeg](https://ffmpeg.org) (LGPL/GPL, depending on the build), builds by [Martin Riedl](https://ffmpeg.martin-riedl.de)
- [Deno](https://deno.com) (MIT)

## Legal

Download only what you have the right to download, and respect the terms of the sites you use. Cratedigger is not affiliated with YouTube or any other site.

## Licence

[MIT](LICENSE)
