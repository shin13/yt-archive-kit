# Architecture notes

## Current boundary

`packages/yt_archive_core` owns local queue persistence and will own archive/job abstractions.
`apps/cli` owns command-line parsing and user-facing terminal output.
`apps/mcp` and `apps/macos` are adapters that should consume the core contract.

## Public-release constraints

- Credentials and cookies are local runtime state, never source files.
- Downloads are explicit user actions; no hidden network service is assumed.
- The core must report per-item status rather than treating a process exit code as a complete batch result.
- The macOS distribution must not require `uv` at runtime.
