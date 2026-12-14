# YTK Architecture

## Package Layout

```text
Package.swift
├── Sources/YTKCore   # Foundation-only core (Domain, Runtime, Process, YtDlp, Storage, Services)
├── Sources/YTKUI     # SwiftUI Views + @Observable AppState
├── Sources/YTKApp    # Thin @main executable & NSApplicationDelegate quit guard
├── Tests/YTKCoreTests
└── scripts/          # fetch-binaries.sh, bundle-app.sh, generate-icon.swift
```

## Self-Contained Runtime Resolution

`BinaryResolver` resolves `yt-dlp` in priority order:

1. Explicit custom path in Settings (if set and executable)
2. Managed self-updated binary at `~/Library/Application Support/YTK/bin/yt-dlp`
3. Bundled standalone binary at `YTK.app/Contents/Resources/bin/yt-dlp`
4. Local `vendor/bin/yt-dlp` (dev convenience)
5. System fallback (`/opt/homebrew/bin`, `/usr/local/bin`)

`ffmpeg` and `ffprobe` resolve from `YTK.app/Contents/Resources/bin/` and are explicitly passed to `yt-dlp` via `--ffmpeg-location`.

## Process Lifecycle & Cancellation

`POSIXProcessRunner` launches external binaries via `posix_spawn` with `POSIX_SPAWN_SETPGROUP` (atomically placing the child in its own process group `pgid == pid`) and redirects `stdin` to `/dev/null`. Cancellation or timeout sends `SIGTERM` to `-pgid` followed by `SIGKILL` after 2 seconds if still alive, ensuring both `yt-dlp` and spawned `ffmpeg` children exit cleanly without orphans.

## Archive & Presence Semantics

- One `QueueItem` holds independent Audio (`MP3`) and Video (`720p` | `1080p`) toggles (enforcing ≥1 selected output).
- Each selected preset runs as an independent variant; parent status aggregates child outcomes (`succeeded`, `skipped`, `partial`, `failed`, `cancelled`, `timed_out`).
- `HistoryStore` appends terminal variant outcomes to canonical JSONL (`~/Library/Application Support/YTK/history.jsonl`).
- `PresenceChecker` treats a `(url, mode)` pair as already archived only when a succeeded history record exists **and** at least one recorded output file still exists and is non-empty on disk.
