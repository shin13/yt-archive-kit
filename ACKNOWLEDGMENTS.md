# Acknowledgments & Third-Party Notices

YTK is built on top of open-source projects maintained by their respective communities. Thank you to all contributors.

## Core Runtime & Bundled Binaries

When packaged into a standalone `YTK.app` release archive via `scripts/fetch-binaries.sh` and `scripts/bundle-app.sh`, the following third-party binaries are included in `YTK.app/Contents/Resources/bin/`:

- **[yt-dlp](https://github.com/yt-dlp/yt-dlp)** — Media metadata inspection and download engine (`yt-dlp_macos` standalone release). License: [The Unlicense](https://github.com/yt-dlp/yt-dlp/blob/master/LICENSE).
- **[QuickJS-NG](https://github.com/quickjs-ng/quickjs)** — Lightweight standalone JavaScript engine (`qjs-darwin-arm64`) used by `yt-dlp` for YouTube EJS player challenge evaluation. License: [MIT License](https://github.com/quickjs-ng/quickjs/blob/master/LICENSE).
- **[FFmpeg & FFprobe](https://ffmpeg.org/)** — Media remuxing, subtitle embedding, and MP3 audio extraction. Precompiled static macOS arm64 builds are fetched from **[Martin Riedl's FFmpeg builds](https://ffmpeg.martin-riedl.de/)**, which include GPL-licensed components (GPLv3). Corresponding build configurations and upstream source code are published at [ffmpeg.martin-riedl.de](https://ffmpeg.martin-riedl.de/) and [ffmpeg.org](https://ffmpeg.org/download.html).

## Platform & CI

- **Swift & SwiftUI** (Apple macOS SDK 14+) — Native desktop UI, networking, WebKit sign-in sheet, and Swift Testing framework.
- **GitHub Actions** & **[actions/checkout](https://github.com/actions/checkout)** — Continuous integration.

## Licensing Notice

YTK's own Swift source code and scripts in this repository are licensed under the **MIT License** (see [LICENSE](LICENSE)). Prebuilt release archives that bundle static GPL builds of `ffmpeg` / `ffprobe` are redistributed in accordance with their respective upstream licenses; please review each bundled component's license terms before redistributing binaries.
