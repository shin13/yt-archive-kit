# macOS app

This directory contains a minimal native SwiftUI app using the same core contract as the CLI.
Metadata inspection and dry-run preview are connected through the local `ytak-bridge`; archive execution remains prototype-only.

The first product direction is a compact normal main-window app rather than a menu bar utility. The
app supports one URL per Add action, metadata inspection, queue preview, per-item output selection,
independent media-folder controls, light/dark/system appearance, and prototype archive status transitions.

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
- Preview confirms resolved metadata, selected output variants, and core preflight decisions; Archive performs
  the actual download.

Archive execution is still prototype-only. Preflight currently runs with replacement disabled; explicit
replace confirmation, Archive integration, and the production fan-out of a single item into independent
audio/video archive jobs remain deferred.

For fixture-only UI testing, launch with `YTAK_BRIDGE_FIXTURE=1`; this avoids network access and returns
explicit fixture metadata. Without that environment variable, the app invokes the production yt-dlp
metadata inspector through `ytak-bridge`.

Packaging and dependency strategy remain open: development may use the Python workspace, while a release
must provide a self-contained and signed distribution without requiring users to install `uv`.

Run the prototype:

```bash
cd apps/macos
swift run
```
