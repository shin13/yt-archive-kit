# macOS app

This directory contains a minimal native SwiftUI prototype using the same core contract as the CLI.
The current prototype is intentionally mock-only: it does not contact the network or download media.

The first product direction is a compact normal main-window app rather than a menu bar utility. The
prototype supports one URL per Add action, queue preview, mock title/channel/playlist metadata,
per-item output selection, independent media-folder controls, light/dark/system appearance, and mock
archive status transitions.

Product decisions currently represented in the prototype:

- The queue is a compact fixed-height region so Archive settings do not move when items are added.
- Each queue item can select Audio, Video, or both; at least one output must remain selected.
- New queue items default to Video. The format controls are item-level, not queue-wide.
- Default media locations are `~/Movies/ytak/` for video and `~/Music/ytak/` for audio.
- Video and audio locations have separate Choose… and Open controls.
- Planned media layout is `<output>/<channel>/<playlist>/<media>` for playlists and
  `<output>/<channel>/<media>` for individual videos.
- The main window opens at a compact size with the URL field focused. The appearance control is an
  icon cycle (System → Light → Dark), not a dropdown.
- Preview keeps dismissal in an always-visible Close action and does not show history or destination
  summary rows.
- Real metadata lookup should happen after Add through the core inspection contract, not through
  duplicated Swift-side parsing.
- Preview confirms resolved metadata and selected output variants; Archive performs the actual download.

This prototype remains intentionally mock-only. Existing-file checks, skip/replace policy, and the
production fan-out of a single item into independent audio/video archive jobs belong to the core
integration stage.

Packaging and dependency strategy remain open: development may use the Python workspace, while a release
must provide a self-contained and signed distribution without requiring users to install `uv`.

Run the prototype:

```bash
cd apps/macos
swift run
```
