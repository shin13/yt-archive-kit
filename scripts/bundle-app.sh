#!/usr/bin/env bash
# Path: scripts/bundle-app.sh
# Brief: Build YTK with SwiftPM and assemble a self-contained, ad-hoc signed YTK.app bundle.

set -euo pipefail

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "ERROR: bundle-app.sh targets Apple Silicon (arm64); detected $(uname -m)." >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
VENDOR_BIN_DIR="${ROOT_DIR}/vendor/bin"
DIST_DIR="${ROOT_DIR}/dist"
APP_NAME="YTK"
APP_BUNDLE="${DIST_DIR}/${APP_NAME}.app"
APP_VERSION="${YTK_VERSION:-1.1.0}"
APP_VERSION="${APP_VERSION#v}"
APP_BUILD="${YTK_BUILD_NUMBER:-${APP_VERSION}}"
CONFIG="release"
INSTALL_TO_APPLICATIONS=0
LAUNCH_AFTER_BUILD=0

for arg in "$@"; do
  case "${arg}" in
    --debug) CONFIG="debug" ;;
    --release) CONFIG="release" ;;
    --install) INSTALL_TO_APPLICATIONS=1 ;;
    --run) LAUNCH_AFTER_BUILD=1 ;;
    -h|--help)
      echo "Usage: $0 [--debug|--release] [--install] [--run]"
      exit 0
      ;;
    *)
      echo "Unknown option: ${arg}" >&2
      exit 1
      ;;
  esac
done

for tool in yt-dlp qjs ffmpeg ffprobe; do
  if [[ ! -x "${VENDOR_BIN_DIR}/${tool}" ]]; then
    echo "ERROR: Missing bundled binary ${VENDOR_BIN_DIR}/${tool}." >&2
    echo "Run ./scripts/fetch-binaries.sh first to download standalone binaries." >&2
    exit 1
  fi
done

for notice in \
  "${ROOT_DIR}/LICENSE" \
  "${ROOT_DIR}/ACKNOWLEDGMENTS.md" \
  "${ROOT_DIR}/LICENSES/GPL-3.0-only.txt" \
  "${ROOT_DIR}/LICENSES/QuickJS-NG-MIT.txt" \
  "${ROOT_DIR}/LICENSES/yt-dlp-Unlicense.txt"
do
  if [[ ! -f "${notice}" ]]; then
    echo "ERROR: Missing required license/notice file ${notice}." >&2
    exit 1
  fi
done

echo "==> Building ${APP_NAME} (${CONFIG})..."
cd "${ROOT_DIR}"
swift build -c "${CONFIG}" --product "${APP_NAME}"
BIN_PATH="$(swift build -c "${CONFIG}" --show-bin-path)/${APP_NAME}"

if [[ ! -x "${BIN_PATH}" ]]; then
  echo "ERROR: Expected executable not found at ${BIN_PATH}" >&2
  exit 1
fi

echo "==> Assembling ${APP_BUNDLE}..."
rm -rf "${APP_BUNDLE}"
mkdir -p "${APP_BUNDLE}/Contents/MacOS"
mkdir -p "${APP_BUNDLE}/Contents/Resources/bin"
mkdir -p "${APP_BUNDLE}/Contents/Resources/Licenses"

install -m 755 "${BIN_PATH}" "${APP_BUNDLE}/Contents/MacOS/${APP_NAME}"
install -m 755 "${VENDOR_BIN_DIR}/yt-dlp" "${APP_BUNDLE}/Contents/Resources/bin/yt-dlp"
install -m 755 "${VENDOR_BIN_DIR}/qjs" "${APP_BUNDLE}/Contents/Resources/bin/qjs"
install -m 755 "${VENDOR_BIN_DIR}/ffmpeg" "${APP_BUNDLE}/Contents/Resources/bin/ffmpeg"
install -m 755 "${VENDOR_BIN_DIR}/ffprobe" "${APP_BUNDLE}/Contents/Resources/bin/ffprobe"

echo "==> Bundling licenses and third-party provenance..."
LICENSES_OUT="${APP_BUNDLE}/Contents/Resources/Licenses"
install -m 644 "${ROOT_DIR}/LICENSE" "${LICENSES_OUT}/LICENSE"
install -m 644 "${ROOT_DIR}/ACKNOWLEDGMENTS.md" "${LICENSES_OUT}/ACKNOWLEDGMENTS.md"
install -m 644 "${ROOT_DIR}/LICENSES/GPL-3.0-only.txt" "${LICENSES_OUT}/GPL-3.0-only.txt"
install -m 644 "${ROOT_DIR}/LICENSES/QuickJS-NG-MIT.txt" "${LICENSES_OUT}/QuickJS-NG-MIT.txt"
install -m 644 "${ROOT_DIR}/LICENSES/yt-dlp-Unlicense.txt" "${LICENSES_OUT}/yt-dlp-Unlicense.txt"

YTDLP_VER="$(env -i PATH=/usr/bin:/bin "${VENDOR_BIN_DIR}/yt-dlp" --version 2>/dev/null | head -n 1 || echo unknown)"
QJS_VER="$(env -i PATH=/usr/bin:/bin "${VENDOR_BIN_DIR}/qjs" --version 2>/dev/null | head -n 1 || echo unknown)"
FFMPEG_VER="$(env -i PATH=/usr/bin:/bin "${VENDOR_BIN_DIR}/ffmpeg" -version 2>/dev/null | head -n 3 || echo unknown)"
FFPROBE_VER="$(env -i PATH=/usr/bin:/bin "${VENDOR_BIN_DIR}/ffprobe" -version 2>/dev/null | head -n 3 || echo unknown)"
BUILD_UTC="$(date -u '+%Y-%m-%dT%H:%M:%SZ')"

cat > "${LICENSES_OUT}/BUNDLED-VERSIONS.txt" <<PROVENANCE
YTK ${APP_VERSION} (build ${APP_BUILD})
Bundled on: ${BUILD_UTC}

Corresponding Source & Upstream Repositories
- YTK (MIT): https://github.com/shin13/yt-archive-kit
- yt-dlp (The Unlicense): https://github.com/yt-dlp/yt-dlp
- QuickJS-NG (MIT): https://github.com/quickjs-ng/quickjs
- FFmpeg / FFprobe (GPLv3):
  - Prebuilt macOS arm64 binaries & build scripts: https://ffmpeg.martin-riedl.de/
  - Upstream FFmpeg source code: https://ffmpeg.org/download.html

Bundled Binary Versions
- yt-dlp: ${YTDLP_VER}
- qjs (QuickJS-NG): ${QJS_VER}

--- ffmpeg -version ---
${FFMPEG_VER}

--- ffprobe -version ---
${FFPROBE_VER}
PROVENANCE
chmod 644 "${LICENSES_OUT}/BUNDLED-VERSIONS.txt"

echo "==> Generating AppIcon.icns..."
swift "${ROOT_DIR}/scripts/generate-icon.swift" "${APP_BUNDLE}/Contents/Resources/AppIcon.icns"

cat > "${APP_BUNDLE}/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key>
    <string>en</string>
    <key>CFBundleDisplayName</key>
    <string>YTK</string>
    <key>CFBundleExecutable</key>
    <string>YTK</string>
    <key>CFBundleIconFile</key>
    <string>AppIcon</string>
    <key>CFBundleIdentifier</key>
    <string>local.ytk.app</string>
    <key>CFBundleInfoDictionaryVersion</key>
    <string>6.0</string>
    <key>CFBundleName</key>
    <string>YTK</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>${APP_VERSION}</string>
    <key>CFBundleVersion</key>
    <string>${APP_BUILD}</string>
    <key>LSApplicationCategoryType</key>
    <string>public.app-category.utilities</string>
    <key>LSMinimumSystemVersion</key>
    <string>14.0</string>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSPrincipalClass</key>
    <string>NSApplication</string>
</dict>
</plist>
PLIST

xattr -dr com.apple.quarantine "${APP_BUNDLE}" 2>/dev/null || true

echo "==> Applying ad-hoc code signature..."
codesign --force --deep --sign - "${APP_BUNDLE}"
codesign --verify --deep --strict "${APP_BUNDLE}"

BUNDLE_SIZE="$(du -sh "${APP_BUNDLE}" | awk '{ print $1 }')"
echo "==> Built ${APP_BUNDLE} (${BUNDLE_SIZE})"

if [[ "${INSTALL_TO_APPLICATIONS}" -eq 1 ]]; then
  echo "==> Installing to /Applications/${APP_NAME}.app..."
  STAGE_APP="/Applications/.${APP_NAME}.app.staging.$$"
  rm -rf "${STAGE_APP}"
  ditto "${APP_BUNDLE}" "${STAGE_APP}"
  rm -rf "/Applications/${APP_NAME}.app"
  mv "${STAGE_APP}" "/Applications/${APP_NAME}.app"
  echo "    Installed: /Applications/${APP_NAME}.app"
fi

if [[ "${LAUNCH_AFTER_BUILD}" -eq 1 ]]; then
  if [[ "${INSTALL_TO_APPLICATIONS}" -eq 1 ]]; then
    open "/Applications/${APP_NAME}.app"
  else
    open "${APP_BUNDLE}"
  fi
fi
