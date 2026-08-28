# YT Archive Kit

`ytak` is a local-first toolkit for preserving video and audio that you want to keep. It is designed around repeatable archives rather than one-off downloads.

## Current status

The core and CLI currently support:

- ordered URL queue with versioned persistence and legacy-list migration
- `video_720p` and `audio_mp3` presets
- dry-run, timeout, archive skip detection, and output validation
- structured per-item results and JSONL/Markdown history
- playlist item observations, declared item counts, and partial-job detection
- subprocess timeout and cancellation handling with process-group termination

Playlist start／completion events correlate failed items with URL and index when yt-dlp emits `before_dl` events. Pure process-level errors without item events remain unattributed.
MCP and macOS adapters remain deferred until the core contract is stable.

## Development

Requirements: Python 3.11+ and [uv](https://docs.astral.sh/uv/).

```bash
uv sync --package ytak-cli --extra download
uv run pytest
uv run ruff check .
uv run --package ytak-cli ytak --help
```

## Queue commands

```bash
uv run --package ytak-cli ytak add "https://www.youtube.com/watch?v=..."
uv run --package ytak-cli ytak list
uv run --package ytak-cli ytak clear
```

## Archive commands

```bash
uv run --package ytak-cli ytak archive --preset video_720p --dry-run
uv run --package ytak-cli ytak archive --preset audio_mp3
uv run --package ytak-cli ytak archive --preset video_720p --timeout 300
uv run --package ytak-cli ytak archive --preset video_720p --output /path/to/output
uv run --package ytak-cli ytak archive --preset video_720p --cookie-file /path/to/cookies.txt
```

The `download` extra installs `yt-dlp` for real archive runs. ffmpeg must also be available on `PATH` when the selected preset needs external conversion or post-processing.

## History

```bash
uv run --package ytak-cli ytak history
uv run --package ytak-cli ytak history --format json
uv run --package ytak-cli ytak history --limit 20
```

History is stored in the platform user data directory as canonical append-only JSONL plus a Markdown view. Queue data defaults to `data/queue.json` and is ignored by Git.

## Safety

Only archive content that you own, that is in the public domain, or that you have permission to download. The project does not bypass DRM or access controls. Cookies and other credentials must remain local and must never be committed.

## Planned interfaces

- Python core and CLI (`ytak`) for batch archiving
- Native macOS app using the same core contract
- Optional MCP adapter for agent-controlled, local downloads

## License

License selection is pending before the first public release.
