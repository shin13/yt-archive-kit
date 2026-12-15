# YTK

Self-contained native macOS desktop app for archiving YouTube videos, Shorts, playlists, and MP3 audio using bundled `yt-dlp`, `QuickJS-NG`, and `ffmpeg`.

## Download (macOS 14+, Apple Silicon)

Download the latest `YTK-vX.Y.Z-macos-arm64.zip` from [GitHub Releases](https://github.com/shin13/yt-archive-kit/releases), extract `YTK.app`, and move it to `/Applications`.

Because releases are ad-hoc signed (not notarized with a paid Apple Developer ID), run once in Terminal before first launch:

```bash
xattr -dr com.apple.quarantine /Applications/YTK.app
```

*(Alternatively, open once → System Settings → Privacy & Security → Open Anyway.)*

## Features

- **Zero runtime dependencies**: Bundles official standalone `yt-dlp_macos`, lightweight QuickJS-NG (`qjs`, 1.3 MB for YouTube EJS JS challenges), and static arm64 `ffmpeg`/`ffprobe` directly inside `YTK.app`.
- **Built-in YouTube Sign-In (opt-in)**: Isolated ephemeral WebView (`Settings → Auth → YouTube Login`) with zero Full Disk Access or Chrome Keychain prompts; also supports `Browser` and `Cookies File` fallbacks plus a **Test Auth / Cookies** button.
- **Account Protection Pacing**: Optional toggle (`Settings → General`) capping concurrency to 1, serializing batch inspects, and adding randomized `5–15s` download/subtitle delays to reduce bot-check risk.
- **Per-item multi-format toggles & YouTube Shorts**: Select any combination of `720p`, `1080p`, and `MP3` per row (or configure defaults + MP3 bitrate `Best VBR` / `320k` / `256k` / `192k` / `128k` under `Settings → Formats`); uses `yt-dlp` shortest-dimension sorting (`-S res:`) so vertical 9:16 Shorts download at full 720p/1080p.
- **QuickTime-friendly outputs with quality suffixes**: Videos prefer H.264/AAC `.mp4` (`Title [1080p].mp4`, `Title [720p].mp4`) with embedded `zh-TW`/`en.*` subtitles, thumbnail, and metadata; audio saves `.mp3` (`Title [VBR].mp3`, `Title [192k].mp3`, etc.) with embedded cover art so resolutions and bitrates never collide.
- **UX-grouped Queue & actionable auth recovery**: Groups items in priority order (`Downloading` → `Fetching Video Info` → `Needs Attention` → `Ready to Start` → `Completed`) with group-level `Start All`, live video/channel/author progress, and root-cause authentication recovery prompts with one-click retry after sign-in.
- **In-app `yt-dlp` self-update**: Check and install official GitHub Releases with SHA-256 verification into `~/Library/Application Support/YTK/bin/yt-dlp` (`Settings → Updates`), with opt-in launch check and one-click rollback to bundled version.
- **Bilingual UI & native themes**: Instant Traditional Chinese (繁體中文) / English switching, Light / Dark / System theme sync, searchable History with Reveal in Finder, and POSIX process-group cleanup on cancel/quit.

## Build from Source (macOS 14+, Apple Silicon)

1. Download and verify standalone binaries (once, or whenever refreshing bundled tools):

```bash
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

4. Package a versioned GitHub Release archive + `SHA256SUMS.txt`:

```bash
./scripts/package-release.sh v1.1.0
```

## File Locations

- Video output (default): `~/Movies/YTK/<Channel>/<Title> [1080p].mp4` (or `[720p]`)
- Audio output (default): `~/Music/YTK/<Channel>/<Title> [VBR].mp3` (or `[320k]`/`[256k]`/`[192k]`/`[128k]`)
- Playlists: `<OutputRoot>/<Channel>/<Playlist>/<Index> - <Title> [<Quality>].<ext>`
- App state & history: `~/Library/Application Support/YTK/` (`history.jsonl`, `queue.json`, `settings.json`, `session-cookies.txt`, `bin/yt-dlp`)

## Safety & Scope

Only archive content you own, public-domain content, or content you are authorized to download. YTK does not bypass DRM; cookie authentication defaults to `None` and is strictly opt-in under `Settings → Auth`.

## License

MIT. See [LICENSE](LICENSE) and [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md).
