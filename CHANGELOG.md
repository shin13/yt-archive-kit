# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.3.0] - 2026-12-31

### Added
- **In-app YouTube Search** (`Search` sidebar tab): search YouTube locally via bundled `yt-dlp` (`ytsearchN:`) with zero API keys, displaying thumbnails, durations, and view counts with one-click **Add to Queue** and **Follow Channel in Watchlist** actions.
- **Watchlist incremental sync** (`Watchlist` sidebar tab): track YouTube channels (`@handle`, `@handle/shorts`, `/channel/...`) and playlists in `~/Library/Application Support/YTK/watchlist.json`, with per-source format selection (`720p` / `1080p` / `MP3`), configurable latest-N cap (default `5`, range `1–50`), one-click **Mark Existing Archived** baseline snapshots, and manual single/batch **Check for Updates** without background polling.
- Smart drag-and-drop routing in the main window (drops add to Watchlist when on the Watchlist tab, or Queue otherwise) and per-preset deduplication against tracked baseline IDs, active queue items, and archived history records.

## [1.2.0] - 2026-12-28

### Added
- **Subtitle enhancements** (`Settings → Formats`): optional auto-generated subtitle fallback (`--write-auto-subs`) and a unified 3-way subtitle output selector (`Embed in MP4 only`, `Embed in MP4 + keep .srt`, `Save standalone .srt only`).
- **Archival extras for video** (`Settings → Formats`): optional saving of video descriptions (`.description`), cleaned metadata (`.info.json` via `--clean-info-json`), and standalone `.jpg` thumbnails alongside video files (keeping the flat directory layout and leaving MP3 audio untouched, with multi-video deduplication).
- **YTK app update checker & Homebrew Cask packaging**: GitHub Releases update checker for `YTK.app` under `Settings → Updates` (with optional launch banner) and automatic `dist/ytk.rb` Homebrew Cask generation in `scripts/package-release.sh`.
- Concise bilingual documentation (`README.md` and `README.zh-TW.md`) with native Retina UI screenshots of the Queue and Settings windows.
- Verbatim third-party license texts under `LICENSES/` (`GPL-3.0-only.txt`, `QuickJS-NG-MIT.txt`, `yt-dlp-Unlicense.txt`).
- Automatic bundling of `LICENSE`, `ACKNOWLEDGMENTS.md`, third-party licenses, and generated `BUNDLED-VERSIONS.txt` into `YTK.app/Contents/Resources/Licenses/` during packaging (`scripts/bundle-app.sh` and `scripts/package-release.sh`).

## [1.1.0] - 2026-12-15

### Added
- Multi-select video qualities (`720p`, `1080p`, and `MP3` in any combination per queue item) with backwards-compatible v1.0.0 persistence decoding.
- Configurable default MP3 audio quality (`Best VBR`, `320k`, `256k`, `192k`, `128k`) under `Settings → Formats`.
- Quality filename suffixes (`[720p]`, `[1080p]`, `[VBR]`, `[320k]`–`[128k]`) across single videos and playlists to prevent file collisions.
- Dedicated `Fetching Video Info` queue group, group-level `Start All` action, next-step hints, and ready-item counts on the primary CTA.
- Root-cause authentication recovery hints (`AuthFailureGuidanceKind`), one-click YouTube sign-in from `None`, and one-click retry for affected queue items after auth test succeeds.

### Changed
- Renamed queued item labels to `Ready to Start` (`待開始`).
- Migrated GitHub Actions macOS CI runner from retired `macos-14` to `macos-latest`.

## [1.0.0] - 2026-12-14

### Added
- Redesigned YTK as a self-contained native macOS 14+ (Apple Silicon) SwiftUI desktop app (`YTKCore`, `YTKUI`, `YTKApp`) bundling `yt-dlp`, `QuickJS-NG`, and static `ffmpeg`/`ffprobe`.
- Isolated opt-in YouTube Login WebView (`Settings → Auth`), plus Browser and Cookies File fallbacks with `Test Auth / Cookies`.
- Optional Account Protection Pacing (`Settings → General`), QuickTime-friendly H.264/AAC `.mp4` with embedded subtitles, `.mp3` with cover art, and vertical 9:16 Shorts resolution handling.
- In-app SHA-256 verified `yt-dlp` self-update and rollback (`Settings → Updates`).
- Bilingual UI (English / 繁體中文), Light / Dark / System appearance sync, searchable History with Reveal in Finder, and POSIX process-group cleanup on cancel/quit.
- Release packaging script (`scripts/package-release.sh`) producing `YTK-vX.Y.Z-macos-arm64.zip` and `SHA256SUMS.txt`.

## [0.1.0] - 2026-08-28

### Added
- Initial public release of `yt-archive-kit` (pre-native macOS redesign).

[Unreleased]: https://github.com/shin13/yt-archive-kit/compare/v1.3.0...HEAD
[1.3.0]: https://github.com/shin13/yt-archive-kit/compare/v1.2.0...v1.3.0
[1.2.0]: https://github.com/shin13/yt-archive-kit/compare/v1.1.0...v1.2.0
[1.1.0]: https://github.com/shin13/yt-archive-kit/compare/v1.0.0...v1.1.0
[1.0.0]: https://github.com/shin13/yt-archive-kit/compare/v0.1.0...v1.0.0
[0.1.0]: https://github.com/shin13/yt-archive-kit/releases/tag/v0.1.0
