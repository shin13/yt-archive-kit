# Contributor Instructions

## Project Rules

- App name is `YTK` (`YTK.app`), a self-contained native macOS 14+ SwiftUI desktop app.
- Keep all business logic, yt-dlp command building, parsers, process-group lifecycle, persistence, and self-update verification in `Sources/YTKCore` (zero SwiftUI dependency).
- Keep SwiftUI views and `@Observable` state in `Sources/YTKUI`, and keep `Sources/YTKApp` as a minimal `@main` entrypoint so migrating to a thin Xcode wrapper remains trivial.
- Every Swift and shell source file starts with a 2-line repo-relative header (`// Path:` / `// Brief:` or `# Path:` / `# Brief:`).
- Standard verification: `swift test` and `./scripts/bundle-app.sh` (or `./scripts/package-release.sh vX.Y.Z` for release archives).
- Local session state (`HANDOFF.md`, `STATE.md`) is gitignored; keep both updated at session closeout.
- Never commit bundled binaries (`vendor/bin/`), built apps (`dist/`, `*.app`), cookies, downloaded media, queue/history data, logs, or personal URLs.
- Do not bypass DRM or access controls.
- Keep all local runtime state in `~/Library/Application Support/YTK/` (never inside the repository).
