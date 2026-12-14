# YTK Specification

## Product Scope

Self-contained native macOS 14+ desktop app (`YTK.app`) for personal video/audio archiving built in pure Swift + SwiftUI over bundled standalone `yt-dlp_macos` and static `ffmpeg`/`ffprobe`.

## Core Decisions

- **Architecture**: Three-target SwiftPM package (`YTKCore`, `YTKUI`, `YTKApp`) + shell bundling (`scripts/bundle-app.sh`) producing an ad-hoc signed `.app` bundle.
- **Presets**: Per-item Audio (`MP3`) toggle + Video (`720p` / `1080p`) selection; at least one output must remain active.
- **Media defaults**:
  - Video: QuickTime-friendly `.mp4` (`avc1`/`mp4a` preferred, remuxed to `.mp4`), embedded subtitles (`zh-TW, en.*`), embedded thumbnail and metadata.
  - Audio: Highest-quality `.mp3` with embedded cover art and metadata.
- **Output layout**:
  - Single video: `<root>/<Channel>/<Title>.<ext>`
  - Playlist: `<root>/<Channel>/<Playlist>/<Index> - <Title>.<ext>`
- **Concurrency**: Default 2 concurrent downloads (configurable 1–4 in Settings).
- **Duplicate handling**: Separate Video/Audio tracking. Skip only when canonical history AND a non-empty file on disk exist; explicit Replace prompt overrides; deleted files automatically allow re-download.
- **Self-update**: Manual button + opt-in check-on-launch toggle. Downloads official `yt-dlp_macos` + `SHA2-256SUMS` from GitHub Releases, verifies SHA-256, smoke-checks `--version`, installs atomically into `~/Library/Application Support/YTK/bin/yt-dlp`, and supports rollback to bundled version.
- **Lifecycle**: Queue persists in `~/Library/Application Support/YTK/queue.json`. Quitting during active downloads prompts confirmation and terminates all child process groups cleanly. Background completion/failure triggers macOS notifications when bundled.
- **Bundled runtime**: Standalone `yt-dlp_macos`, lightweight QuickJS-NG (`qjs`, passed via `--js-runtimes quickjs:<path>`), and static arm64 `ffmpeg`/`ffprobe` inside `YTK.app/Contents/Resources/bin/`.
- **Privacy & Security**: Opt-in authentication defaults to `None` (no cookies read); users may explicitly choose in-app `YouTube Login` (isolated ephemeral `WKWebView` exporting `.youtube.com`/`.google.com` cookies to `~/Library/Application Support/YTK/session-cookies.txt` with `0600` permissions), `Browser` (`--cookies-from-browser`), or a local Netscape `cookies.txt` file in Settings. Cookies are never logged or saved to history, and DRM is never bypassed.
