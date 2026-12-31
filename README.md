# YTK

**English** | [繁體中文](README.zh-TW.md)

Native macOS app for archiving YouTube videos, Shorts, playlists, and MP3 audio — zero setup required.

<p align="center">
  <img src="docs/images/queue-en.png" alt="YTK main queue window" width="840">
</p>

## Install & Upgrade (macOS 14+, Apple Silicon)

**Option A — Homebrew (recommended for easy upgrades):**

```bash
brew install --cask --no-quarantine shin13/tap/ytk
# Upgrade later:
brew update && brew upgrade --cask ytk
```

**Option B — Direct download:**

1. Download `YTK-vX.Y.Z-macos-arm64.zip` from [GitHub Releases](https://github.com/shin13/yt-archive-kit/releases).
2. Unzip and move `YTK.app` to `/Applications` (replace the old copy when upgrading).
3. Clear the quarantine flag once before first launch (releases are ad-hoc signed):

```bash
xattr -dr com.apple.quarantine /Applications/YTK.app
```

*Or open once, then allow in **System Settings → Privacy & Security → Open Anyway**.*

Settings, queue, history, and your YouTube login session are stored in `~/Library/Application Support/YTK/` and stay intact across upgrades.

## Highlights

- **Self-contained**: Bundles `yt-dlp`, `QuickJS-NG`, and `ffmpeg`/`ffprobe` inside `YTK.app` — no Homebrew or Python needed.
- **Multi-format per item**: Toggle any mix of `720p`, `1080p`, and `MP3` per link, including vertical 9:16 Shorts.
- **In-app YouTube Search**: Search YouTube directly inside YTK (no API key needed) and add videos to Queue or follow channels in one click.
- **Channel & playlist Watchlist**: Track favorite YouTube channels and playlists with manual incremental update checks (default cap: latest `5` videos) and one-click **Mark Existing Archived** baselines — no background polling.
- **Clean, QuickTime-ready files**: H.264/AAC `.mp4` with subtitle options (embed, keep `.srt`, auto-caption fallback), optional archival metadata sidecars (`.description`, `.info.json`, thumbnail), and `.mp3` (`VBR` / `320k`–`128k`) with cover art and `[1080p]` / `[VBR]` filename tags.
- **Opt-in YouTube Login**: Isolated in-app sign-in (`Settings → Auth`) with no Keychain or Full Disk Access prompts, plus optional gentle pacing.
- **Built-in update checks**: Check for new `YTK.app` releases and install one-click SHA-256 verified `yt-dlp` updates with rollback (`Settings → Updates`).
- **Native macOS UX**: English / 繁體中文 UI, Light / Dark / System themes, searchable History, and clean subprocess cleanup.

<p align="center">
  <img src="docs/images/settings-en.png" alt="YTK format and subtitle settings" width="520">
</p>

## Default Locations

| Type | Path |
| --- | --- |
| Videos | `~/Movies/YTK/<Channel>/<Title> [1080p].mp4` |
| Audio | `~/Music/YTK/<Channel>/<Title> [VBR].mp3` |
| App data | `~/Library/Application Support/YTK/` |

## Build from Source

```bash
./scripts/fetch-binaries.sh          # Download bundled yt-dlp, qjs, ffmpeg
swift test                           # Run network-free unit tests
./scripts/bundle-app.sh --install --run
```

## Scope & License

Archive only content you own or are authorized to download. YTK does not bypass DRM.  
MIT — see [LICENSE](LICENSE) and [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md).
