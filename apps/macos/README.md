# macOS app

This directory is reserved for a native SwiftUI app using the same core contract as the CLI.
The app should own presentation, settings, queue controls, and process lifecycle; it should not fork
format or archive behavior from the Python core.

Packaging and dependency strategy remain open: development may use the Python workspace, while a release
must provide a self-contained and signed distribution without requiring users to install `uv`.
