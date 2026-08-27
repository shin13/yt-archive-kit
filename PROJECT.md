# Project: YT Archive Kit

建立日期：2026-08-28
專案資料夾：`/path/to/yt-archive-kit`

## Goal

建立一套 local-first 個人影音保存工具，讓使用者把有權保存的影片或音訊下載到本機，支援批次佇列、格式、字幕、metadata 與可重複執行的 archive。

## Product identity

- Product: YT Archive Kit
- CLI: `ytak`
- Repository: `yt-archive-kit`
- Python core package: `yt-archive-core`
- Planned MCP adapter: `yt-archive-mcp`
- Planned macOS app: YT Archive Kit

## Scope order

1. Cross-platform Python core and CLI
2. Native macOS app using the same core contract
3. Optional local-first MCP adapter

## Source of truth

1. User's latest explicit instruction
2. `PROJECT.md`
3. `STATE.md`
4. `MEMORY.md`
5. Code and supporting docs

## Current files

- `packages/yt_archive_core/`: queue/core package
- `apps/cli/`: `ytak` CLI package
- `apps/mcp/`: MCP boundary and planned tools
- `apps/macos/`: macOS app boundary and packaging notes
- `tests/`: root tests
- `docs/architecture.md`: current architecture notes
- `pyproject.toml`, `uv.lock`: uv workspace metadata
