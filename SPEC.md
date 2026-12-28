# YTK Specification

## Product Scope

Self-contained native macOS 14+ desktop app (`YTK.app`) for personal video, Shorts, playlist, and MP3 archiving built in pure Swift + SwiftUI over bundled standalone `yt-dlp_macos`, QuickJS-NG (`qjs`), and static arm64 `ffmpeg`/`ffprobe`.

## Core Decisions

- **Architecture**: Three-target SwiftPM package (`YTKCore`, `YTKUI`, `YTKApp`) + bundling/release scripts (`scripts/fetch-binaries.sh`, `scripts/bundle-app.sh`, `scripts/package-release.sh`) producing an ad-hoc signed `.app` bundle (with bundled OSS licenses under `Contents/Resources/Licenses/`) and Homebrew Cask (`dist/ytk.rb`, published via `shin13/homebrew-tap`).
- **Presets & Shorts**: Per-item multi-select across Audio (`MP3`) and Video (`720p`, `1080p`) in any combination (enforcing ≥1 active output). Uses `yt-dlp` `-S "res:<720|1080>,vcodec:h264,ext:mp4:m4a"` (shortest-dimension sorting) so both horizontal videos and vertical 9:16 YouTube Shorts keep full 720p/1080p resolution.
- **Media defaults**:
  - Video: QuickTime-friendly `.mp4`, configurable subtitles (`zh-TW, en.*`, optional `--write-auto-subs` fallback, 3-way `SubtitleOutputMode`: `embedOnly` via `--compat-options no-keep-subs` / `embedAndKeepSRT` / `standaloneSRTOnly`), optional video-only archival sidecars (`.description`, cleaned `.info.json` via `--clean-info-json`, standalone `.jpg` thumbnail via `--convert-thumbnails jpg`, deduplicated across multi-video runs), embedded thumbnail and metadata, `--trim-filenames 200`, `-P <outputRoot>`.
  - Audio: Configurable `.mp3` quality (`Best VBR`, `320k`, `256k`, `192k`, `128k`) with embedded cover art and metadata.
- **Output layout**:
  - Single video / Shorts: `<root>/<Channel>/<Title> [<720p|1080p|VBR|320k…>].<ext>` (flat sidecars omit quality suffix)
  - Playlist: `<root>/<Channel>/<Playlist>/<Index> - <Title> [<720p|1080p|VBR|320k…>].<ext>`
- **Queue UX & Concurrency**: UX-prioritized queue groups (`Active` → `Fetching Video Info` → `Needs Attention` → `Ready to Start` → `Completed`). Default 2 concurrent downloads (configurable 1–4); optional **Account Protection Pacing** caps concurrency to 1, serializes batch inspects with 1s spacing, and adds randomized `5–15s` download and subtitle delays.
- **Duplicate handling**: Per-preset (`720p` / `1080p` / `MP3`) tracking with canonical YouTube URL normalization (`youtu.be`, `m.youtube.com`, `/shorts/`, tracking params stripped). Skips only when canonical history AND a non-empty regular file on disk exist; explicit Replace prompt overrides; deleted files automatically allow re-download.
- **Updates**: Under `Settings → Updates`, supports both **YTK App** update checks (`AppUpdateChecker` querying `shin13/yt-archive-kit` GitHub Releases with SemVer comparison and trusted HTTPS URL validation) and **`yt-dlp` Engine** updates (manual button + opt-in check-on-launch, SHA-256 verification of `yt-dlp_macos` + `SHA2-256SUMS`, `--version` smoke check, atomic install into `~/Library/Application Support/YTK/bin/yt-dlp`, and rollback to bundled version).
- **Localization & Themes**: 5-tab Settings (`General`, `Formats`, `Auth`, `Tools`, `Updates`), live Traditional Chinese (繁體中文) / English switching, and synchronized Light / Dark / System appearance across all windows.
- **Lifecycle**: Queue persists in `~/Library/Application Support/YTK/queue.json`. Quitting during active downloads prompts confirmation (defaulting to Keep Running) and terminates all active child process groups synchronously. Background completion/failure triggers macOS notifications when bundled.
- **Bundled runtime**: Standalone `yt-dlp_macos`, lightweight QuickJS-NG (`qjs`, passed via `--js-runtimes quickjs:<path>`), and static arm64 `ffmpeg`/`ffprobe` inside `YTK.app/Contents/Resources/bin/`.
- **Privacy & Security**: Opt-in authentication defaults to `None` (no cookies read); users may explicitly choose in-app `YouTube Login` (isolated ephemeral `WKWebView` exporting `.youtube.com`/`.google.com` cookies via `0600` atomic POSIX `open`+`rename` into `~/Library/Application Support/YTK/session-cookies.txt`, scoped strictly to HTTPS YouTube URLs), `Browser` (`--cookies-from-browser`), or a local Netscape `cookies.txt` file in `Settings → Auth`. All `yt-dlp` invocations pass `--ignore-config`, `--no-color`, and `--` before URLs. Cookies are never logged or saved to history, and DRM is never bypassed.
