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

## Inspection and output variants

URL inspection is an application use case (`InspectUrl`) behind `MetadataInspectorPort`. It returns a
structured `InspectionResult` and does not write download history. Invalid input and adapter failures
remain machine-readable so adapters can preserve the URL and offer retry/remove instead of creating
fake metadata.

An `ArchiveItemPlan` represents one source item and one or more selected `ArchiveVariant` values. A
variant has its own stable identity, mode, and preset. `ArchiveService.run_plans` expands each plan into
backward-compatible child `ArchiveRequest` values, preserves parent/variant identity through terminal
results and history, and exposes parent aggregation. `HistoryArchivePresence` provides a read-only
preflight adapter: only a matching succeeded history record whose recorded output paths still exist is
considered archived.

The bridge currently supports a parent-plan `preview` payload with one or more selected variants per item.
Each plan carries `item_id` and URL; each variant carries `variant_id`, mode, and preset. The response
contains child `items` plus parent `parents` aggregation. The legacy single `url`/`mode`/`preset`
payload remains a compatibility fallback.

The bridge also supports `preflight` with the same parent-plan shape and an optional boolean `replace`.
Its response contains one `disposition` (`ready` or `skip`) per variant. The bridge reads canonical
history from `YTAK_DATA_HOME/history.jsonl`; replacement is never inferred or enabled implicitly.

The bridge also supports `archive` with explicit `output_roots.video` and `output_roots.audio` paths. Each child request selects the root matching its mode; the legacy common `output_root` remains accepted for compatibility. Fixture mode is explicit and uses isolated temporary roots, while production mode uses the supplied media roots and `~/.ytak/archive.txt` for yt-dlp archive metadata.

## Current result semantics

- A successful item requires a non-empty regular output file.
- An archive hit is `skipped`, not `succeeded`.
- Mixed item outcomes produce `partial` and a non-zero CLI exit code.
- Missing indexed playlist completion events produce `partial_playlist_failure`.
- `before_dl:YTAK_ITEM_START` and `after_move:YTAK_ITEM` events are paired by URL and playlist index; missing completion becomes an item-level partial failure.
- A process-level playlist failure without any item event is retained as an unattributed failure result.

## Runtime data and security

History and archives belong in platform user data directories. Queue data, cookies, logs, download archives, and media are runtime data and must not enter source control. Downloads are explicit user actions; DRM and access-control bypass are out of scope.

## Deferred work

- connect the new opt-in fixture-only bridge archive operation to the Swift adapter
- replace fixture archive execution with production core downloader integration
- add archive progress, cancellation, and terminal-state UI
- attribution for pure process-level yt-dlp failures without item events
- history view/recovery
- MCP adapter
- macOS production packaging and distribution
