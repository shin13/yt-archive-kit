# YTK Architecture

## Package Layout

```text
Package.swift
├── Sources/YTKCore   # Foundation-only core (Domain, Runtime, Process, YtDlp, Storage, Services)
├── Sources/YTKUI     # SwiftUI Views, L10n, YTKTheme, and @Observable AppState
├── Sources/YTKApp    # Thin @main executable & NSApplicationDelegate quit guard
├── Tests/YTKCoreTests
└── scripts/          # fetch-binaries.sh, bundle-app.sh, package-release.sh, generate-icon.swift
```

## Self-Contained Runtime Resolution

`BinaryResolver` resolves `yt-dlp` in priority order:

1. Explicit custom path in Settings (if set and executable)
2. Managed self-updated binary at `~/Library/Application Support/YTK/bin/yt-dlp`
3. Bundled standalone binary at `YTK.app/Contents/Resources/bin/yt-dlp`
4. Local `vendor/bin/yt-dlp` (`#if DEBUG` development builds only)
5. System fallback (`/opt/homebrew/bin`, `/usr/local/bin`)

`ffmpeg`, `ffprobe`, and `qjs` (QuickJS-NG) resolve from `YTK.app/Contents/Resources/bin/` and are explicitly passed to `yt-dlp` via `--ffmpeg-location` and `--js-runtimes quickjs:<path>`.

## Process Lifecycle & Cancellation

`POSIXProcessRunner` launches external binaries via `posix_spawn` with `POSIX_SPAWN_SETPGROUP` (atomically placing the child in its own process group `pgid == pid`), sets `FD_CLOEXEC` on all pipe ends, and redirects `stdin` to `/dev/null`. A single-thread non-blocking `poll()` loop drains stdout/stderr as raw bytes (decoded as UTF-8 once at EOF to prevent multi-byte CJK chunk splits). Cancellation or timeout sends `SIGTERM` to `-pgid` with `SIGKILL` escalation after 2 seconds (including if surviving `ffmpeg` grandchildren keep pipes open after `yt-dlp` exits). An `ActiveProcessGroupRegistry` ensures `NSApplicationDelegate.applicationShouldTerminate` terminates all active process groups before app exit.

## Archive, Presence & Persistence Semantics

- One `QueueItem` holds independent multi-select toggles across Audio (`MP3`) and Video (`720p`, `1080p`), enforcing ≥1 selected output via custom `Decodable` (with v1.0.0 legacy single-quality fallback).
- `YtDlpCommandBuilder` enforces `--ignore-config`, `--no-color`, `--` end-of-options before URLs, `-P <outputRoot>` (preventing `%` template crashes), `--trim-filenames 200`, single-line JSON (`%j`) item lifecycle events (`YTK_ITEM_START` / `YTK_ITEM_DONE`), 3-way `SubtitleOutputMode` (`--compat-options no-keep-subs` for `embedOnly`, optional `--write-auto-subs`), and video-only `ArchivalSettings` (`--write-description`, `--write-info-json --clean-info-json`, `--write-thumbnail --convert-thumbnails jpg`, `--no-write-playlist-metafiles`).
- Each selected preset runs as an independent variant; `ArchiveCoordinator` deduplicates video archival sidecars per `outputRoot`, and `ParentStatusAggregator` aggregates child outcomes (`succeeded`, `skipped`, `partial` only when ≥1 variant succeeded/skipped, `failed`, `cancelled`, `timed_out`).
- `AppUpdateChecker` checks `shin13/yt-archive-kit` GitHub Releases with strict SemVer precedence and HTTPS GitHub URL validation alongside `YtDlpUpdater`.
- `HistoryStore` appends terminal variant outcomes to canonical JSONL (`~/Library/Application Support/YTK/history.jsonl`) using `NSLock` + `O_APPEND | O_EXLOCK` and resilient byte-level line splitting.
- `YouTubeSearchService` searches YouTube locally via bundled `yt-dlp` (`--flat-playlist --dump-single-json -- ytsearchN:<query>`, no API key) and converts results into pre-populated `QueueItem`s or normalized `WatchlistEntry` channels.
- `WatchlistStore` persists tracked YouTube channels and playlists atomically in `~/Library/Application Support/YTK/watchlist.json`. `WatchlistService` performs manual bounded `--flat-playlist --playlist-end` fetches (`max(latestLimit, 50)`), deduplicates against tracked IDs, active queue items, and per-preset history records, caps newly enqueued standalone video items to each entry's `latestLimit` (default `5`), and supports baseline snapshots via **Mark Existing Archived**.
- `PresenceChecker` treats a `(canonicalURL, preset)` pair as already archived only when a succeeded history record exists **and** at least one recorded output file resolves to a non-empty regular file on disk.
- `NetscapeCookieFormatter` writes opt-in YouTube session cookies using POSIX `open(..., O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, 0o600)` + `fsync` + `rename` inside a `0o700` Application Support directory.
