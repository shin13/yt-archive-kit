# Workflow

## Start

1. Read `AGENTS.md`, `PROJECT.md`, `MEMORY.md`, and `STATE.md`.
2. Verify `git status` and inspect actual files before edits.
3. Keep runtime data outside tracked source files.

## Development

```bash
uv sync
uv run pytest
uv run ruff check .
```

Use `uv add` / `uv remove` for dependencies. Keep `uv.lock` committed once the project has its first commit.

## Boundaries

- Core behavior belongs in `packages/yt_archive_core`.
- CLI presentation belongs in `apps/cli`.
- MCP and macOS code must consume a stable core contract.
- Credentials, downloaded content, local queue data, and logs are never committed.

## Closeout

Update `STATE.md` and overwrite `HANDOFF.md` with current status, decisions, blockers, and next actions. Verify the file list and tests before claiming completion. Do not commit or push unless explicitly requested.
