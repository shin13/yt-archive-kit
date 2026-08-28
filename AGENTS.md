# Contributor instructions

## Project rules

- CLI command is `ytak`.
- Keep download/archive behavior in `packages/yt_archive_core`.
- Keep CLI, MCP, and macOS layers as adapters over the core contract.
- Use uv: `uv sync`, `uv run pytest`, `uv run ruff check .`.
- Never commit cookies, browser exports, downloaded media, queue data, logs, or personal URLs.
- Do not bypass DRM or access controls.
- Keep local runtime state outside the repository.
