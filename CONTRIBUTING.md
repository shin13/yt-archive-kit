# Contributing

Contributions are welcome after the initial public repository setup.

## Development

```bash
uv sync
uv run pytest
uv run ruff check .
```

Keep download behavior in `packages/yt_archive_core`. CLI, MCP, and macOS layers should remain adapters.
Do not commit cookies, browser exports, downloaded media, local queue data, or logs.
