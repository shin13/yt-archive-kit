# YTK

Self-contained native macOS desktop app for archiving videos and audio from YouTube URLs or playlists using bundled `yt-dlp` and `ffmpeg`.

## Features

- **Zero runtime dependencies**: Bundles official standalone `yt-dlp_macos`, lightweight QuickJS-NG (`qjs`, ~1 MB for instant YouTube JS challenge solving), and static arm64 `ffmpeg`/`ffprobe` directly inside `YTK.app`.
- **Built-in YouTube Sign-In (opt-in)**: Sign in cleanly inside an isolated in-app WebView (`Settings → Formats & Auth → YouTube Login`) with zero Full Disk Access or Chrome Keychain prompts; also supports `Browser` and `cookies.txt` fallbacks.
- **In-app `yt-dlp` self-update**: Check and install official GitHub Releases with SHA-256 verification into `~/Library/Application Support/YTK/bin/yt-dlp` (with one-click rollback to bundled version and optional check-on-launch toggle).
- **Per-item format toggles**: Pick `720p`, `1080p`, `MP3`, or Video + Audio together per queue item.
- **QuickTime-friendly outputs**: Videos prefer H.264/AAC `.mp4` with embedded `zh-TW`/`en.*` subtitles, thumbnail, and metadata; audio saves highest-quality `.mp3` with embedded cover art.
- **Playlists & live progress**: Single compact queue row per playlist with live `index/total`, speed, ETA, and partial failure attribution.
- **Smart duplicate detection**: Tracks Video and Audio separately; skips only when canonical history AND the physical file on disk still exist, with explicit Replace confirmation.
- **Clean lifecycle**: Persistent queue, searchable History tab with Reveal in Finder, background completion notifications, and POSIX process-group cleanup on cancel/quit.

## Build & Install (macOS 14+, Apple Silicon)

1. Download and verify standalone binaries (once, or whenever refreshing bundled `ffmpeg`/`yt-dlp`):

```bash
chmod +x scripts/fetch-binaries.sh scripts/bundle-app.sh
./scripts/fetch-binaries.sh
```

2. Run unit tests (network-free):

```bash
swift test
```

3. Build, ad-hoc sign, and install `YTK.app` to `/Applications`:

```bash
./scripts/bundle-app.sh --install --run
```

## File Locations

- Video output (default): `~/Movies/YTK/<Channel>/<Title>.mp4`
- Audio output (default): `~/Music/YTK/<Channel>/<Title>.mp3`
- Playlists: `<OutputRoot>/<Channel>/<Playlist>/<Index> - <Title>.<ext>`
- App state & history: `~/Library/Application Support/YTK/` (`history.jsonl`, `queue.json`, `settings.json`, `bin/yt-dlp`)

## Safety & Scope

Only archive content you own, public-domain content, or content you are authorized to download. YTK does not bypass DRM; cookie authentication defaults to `None` and is strictly opt-in under Settings → Formats & Auth.

## License

MIT. See [LICENSE](LICENSE) and [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md).
