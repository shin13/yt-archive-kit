# Acknowledgments & Third-Party Notices

YTK is built on top of open-source projects maintained by their respective communities. Thank you to all contributors.

## Core Runtime & Bundled Binaries

When packaged into a standalone `YTK.app` release archive via `scripts/fetch-binaries.sh` and `scripts/bundle-app.sh`, the following third-party binaries are included in `YTK.app/Contents/Resources/bin/`:

- **[yt-dlp](https://github.com/yt-dlp/yt-dlp)** — Media metadata inspection and download engine (`yt-dlp_macos` standalone release). License: [The Unlicense](LICENSES/yt-dlp-Unlicense.txt).
- **[QuickJS-NG](https://github.com/quickjs-ng/quickjs)** — Lightweight standalone JavaScript engine (`qjs-darwin-arm64`) used by `yt-dlp` for YouTube EJS player challenge evaluation. License: [MIT License](LICENSES/QuickJS-NG-MIT.txt).
- **[FFmpeg & FFprobe](https://ffmpeg.org/)** — Media remuxing, subtitle embedding, and MP3 audio extraction. Precompiled static macOS arm64 builds are fetched from **[Martin Riedl's FFmpeg builds](https://ffmpeg.martin-riedl.de/)**, compiled with `--enable-gpl --enable-version3` ([GNU GPLv3](LICENSES/GPL-3.0-only.txt)). Corresponding source code and build configurations are published at [ffmpeg.martin-riedl.de](https://ffmpeg.martin-riedl.de/) and [ffmpeg.org/download.html](https://ffmpeg.org/download.html).

## Platform & CI

- **Swift & SwiftUI** (Apple macOS SDK 14+) — Native desktop UI, networking, WebKit sign-in sheet, and Swift Testing framework.
- **GitHub Actions** & **[actions/checkout](https://github.com/actions/checkout)** — Continuous integration.

## Licensing & Redistribution Notice

YTK's own Swift source code and scripts in this repository are licensed under the **MIT License** (see [LICENSE](LICENSE)).

YTK executes bundled `yt-dlp`, `qjs`, `ffmpeg`, and `ffprobe` strictly as separate child processes (never linked into YTK's binary). Every packaged `YTK.app` release archive includes verbatim license texts and exact bundled binary version/build provenance under `YTK.app/Contents/Resources/Licenses/`:

- `LICENSE` (YTK — MIT)
- `ACKNOWLEDGMENTS.md`
- `GPL-3.0-only.txt` (FFmpeg & FFprobe — GNU GPLv3)
- `QuickJS-NG-MIT.txt` (QuickJS-NG — MIT)
- `yt-dlp-Unlicense.txt` (yt-dlp — The Unlicense)
- `BUNDLED-VERSIONS.txt` (exact bundled versions, FFmpeg configure flags, and corresponding source URLs)
