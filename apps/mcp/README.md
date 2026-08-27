# MCP adapter

This directory is reserved for a future MCP adapter built on top of `yt-archive-core`.
The adapter should expose explicit, validated operations and must not duplicate download logic.

Planned initial tools:

- inspect a URL
- add a URL to a local queue
- list queue items
- request a local download with explicit output settings

The first release should default to stdio transport and local-only operation.
