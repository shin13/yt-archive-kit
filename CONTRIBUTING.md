# Contributing

Contributions, bug reports, and focused pull requests are welcome.

## Development Setup (macOS 14+, Apple Silicon)

1. Ensure Xcode or Xcode Command Line Tools (`xcode-select --install`) are installed.
2. Run unit tests (network-free):

```bash
swift test
```

3. Fetch standalone runtime binaries (`yt-dlp`, `qjs`, `ffmpeg`, `ffprobe`) into ignored `vendor/bin/`:

```bash
./scripts/fetch-binaries.sh
```

4. Build, ad-hoc sign, and launch `YTK.app`:

```bash
./scripts/bundle-app.sh --run
```

## Architecture & Conventions

- Keep all business logic, `yt-dlp` command construction, parsers, process-group lifecycle, persistence, and update verification in `Sources/YTKCore` (zero SwiftUI dependency).
- Keep SwiftUI views and `@Observable` state in `Sources/YTKUI`, and keep `Sources/YTKApp` as a minimal `@main` entrypoint.
- Start every Swift and shell file with a 2-line repo-relative header (`// Path:` / `// Brief:` or `# Path:` / `# Brief:`).
- Use [Conventional Commits](https://www.conventionalcommits.org/) (`feat:`, `fix:`, `docs:`, `refactor:`, `test:`, `chore:`).
- Add focused unit tests in `Tests/YTKCoreTests/` for behavior changes without triggering real network downloads.

## Privacy & Safety

- Never commit bundled binaries (`vendor/bin/`), build outputs (`dist/`, `*.app`, `*.zip`), cookies, downloaded media, queue/history data, logs, or personal URLs.
- Do not add DRM bypass or unauthorized access-control circumvention features.
