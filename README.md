# YT Archive Kit

`ytak` is a local-first toolkit for preserving video and audio that you want to keep.
It is designed around repeatable archives rather than one-off downloads.

## Status

Early development. The first slice establishes the `uv` workspace, core package boundary, CLI package, and persistent URL queue.
The yt-dlp download engine, format presets, subtitles, metadata, macOS app, and MCP adapter will build on this core.

## Development

Requirements: Python 3.11+ and [uv](https://docs.astral.sh/uv/).

```bash
uv sync
uv run pytest
uv run ruff check .
uv run --package ytak-cli ytak --help
```

Add and inspect URLs:

```bash
uv run --package ytak-cli ytak add "https://www.youtube.com/watch?v=..."
uv run --package ytak-cli ytak list
uv run --package ytak-cli ytak clear
```

Runtime queue data is stored in `data/queue.json` by default and is ignored by Git.

## Planned interfaces

- Python core and CLI (`ytak`) for batch archiving
- Native macOS app using the same core contract
- Optional MCP adapter for agent-controlled, local downloads

Only archive content that you own, that is in the public domain, or that you have permission to download.
The project does not bypass DRM or access controls. Cookies and other credentials must remain local and must never be committed.

## License

License selection is pending before the first public release.
