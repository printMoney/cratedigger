# Changelog

## 1.0.0 — 2026-12-01

First release. For macOS 26 or later on Apple silicon.

The app is not notarised: after the first attempt to open it, choose **System Settings ▸ Privacy & Security ▸ Open Anyway** (details in the README).

### Added

- Link field that recognises songs, videos, playlists, albums, channels and several links at once, and shows what you will get before downloading
- Music presets (M4A without re-encoding where possible, original stream, MP3, ALAC/FLAC) and video presets (MP4 that plays on this Mac, original quality)
- Channel archive: stable oldest-to-newest numbering, only new items on the next run, filters and an item picker
- Square cover art and tidy tags
- Queue with parallel downloads, pause, resume, retry, logs, "Copy Command" and plain-English error messages
- Protection for existing files: a download never overwrites or converts a file that was already there, and asks before replacing one
- Library with search, Quick Look and "Download Again"
- Menu bar panel, global shortcut, notifications, Dock badge and progress, keeps the Mac awake while downloading
- Installs and updates yt-dlp, FFmpeg, FFprobe and Deno, with checksum verification

### Known limits

- Jobs with your own `--exec` argument keep yt-dlp's file names
- Subscriptions are not available yet
- English only
