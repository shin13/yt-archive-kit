# Architecture notes

## Boundaries

- `packages/yt_archive_core` owns queue, domain contracts, application orchestration, history, and download infrastructure.
- `apps/cli` owns argument parsing, local path defaults, summaries, and exit-code presentation.
- `apps/mcp` and `apps/macos` remain adapters over the core contract.

## Core flow

```text
queue.json
  → ArchiveRequest + ArchiveConfig
  → ArchiveService
  → DownloaderPort
  → ProcessRunnerPort / yt-dlp
  → ProcessResult / ProcessItemResult
  → ArchiveItemResult / ArchiveJobResult
  → JSONL history + Markdown view
```

The process boundary uses argument lists, captured stdout/stderr, timeout handling, and process-group termination on cancellation. The application layer owns status aggregation and history mapping; it does not print or invoke subprocesses directly.

## Current result semantics

- A successful item requires a non-empty regular output file.
- An archive hit is `skipped`, not `succeeded`.
- Mixed item outcomes produce `partial` and a non-zero CLI exit code.
- Missing indexed playlist completion events produce `partial_playlist_failure`.
- A process-level playlist failure without an item identity is retained as an unattributed failure result.

## Runtime data and security

History and archives belong in platform user data directories. Queue data, cookies, logs, download archives, and media are runtime data and must not enter source control. Downloads are explicit user actions; DRM and access-control bypass are out of scope.

## Deferred work

- reliable yt-dlp failure-event URL identity under `--ignore-errors`
- full CLI cancellation end-to-end verification
- MCP and macOS adapters
