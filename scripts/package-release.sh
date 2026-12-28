#!/usr/bin/env bash
# Path: scripts/package-release.sh
# Brief: Test, build, and package a versioned YTK-vX.Y.Z-macos-arm64.zip archive and SHA256SUMS.txt for GitHub Releases.

set -euo pipefail

if [[ $# -ne 1 ]]; then
  echo "Usage: $0 <version-tag>   (example: $0 v1.0.0)" >&2
  exit 1
fi

VERSION_TAG="$1"
if [[ ! "${VERSION_TAG}" =~ ^v[0-9]+\.[0-9]+\.[0-9]+([.-][0-9A-Za-z.-]+)?$ ]]; then
  echo "ERROR: Version tag must follow SemVer (e.g., v1.0.0 or v1.0.0-beta.1); got '${VERSION_TAG}'" >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DIST_DIR="${ROOT_DIR}/dist"
ARCHIVE_NAME="YTK-${VERSION_TAG}-macos-arm64.zip"
ARCHIVE_PATH="${DIST_DIR}/${ARCHIVE_NAME}"
CHECKSUM_PATH="${DIST_DIR}/SHA256SUMS.txt"
CASK_PATH="${DIST_DIR}/ytk.rb"
PLAIN_VERSION="${VERSION_TAG#v}"

cd "${ROOT_DIR}"

echo "==> Running unit tests..."
swift test

echo "==> Building and bundling YTK.app (${VERSION_TAG})..."
YTK_VERSION="${VERSION_TAG}" ./scripts/bundle-app.sh --release

echo "==> Verifying bundled license notices..."
for required_license in \
  LICENSE \
  ACKNOWLEDGMENTS.md \
  GPL-3.0-only.txt \
  QuickJS-NG-MIT.txt \
  yt-dlp-Unlicense.txt \
  BUNDLED-VERSIONS.txt
do
  if [[ ! -s "${DIST_DIR}/YTK.app/Contents/Resources/Licenses/${required_license}" ]]; then
    echo "ERROR: Missing or empty bundled license artifact: ${required_license}" >&2
    exit 1
  fi
done

echo "==> Packaging ${ARCHIVE_NAME} with ditto..."
rm -f "${ARCHIVE_PATH}" "${CHECKSUM_PATH}" "${CASK_PATH}"
ditto -c -k --sequesterRsrc --keepParent "${DIST_DIR}/YTK.app" "${ARCHIVE_PATH}"

echo "==> Generating SHA256SUMS.txt..."
(cd "${DIST_DIR}" && shasum -a 256 "${ARCHIVE_NAME}" > "SHA256SUMS.txt")
ARCHIVE_SHA256="$(awk '{ print $1 }' "${CHECKSUM_PATH}")"

echo "==> Generating Homebrew Cask (${CASK_PATH})..."
cat > "${CASK_PATH}" <<CASK
cask "ytk" do
  version "${PLAIN_VERSION}"
  sha256 "${ARCHIVE_SHA256}"

  url "https://github.com/shin13/yt-archive-kit/releases/download/v#{version}/YTK-v#{version}-macos-arm64.zip"
  name "YTK"
  desc "Self-contained native macOS app for archiving YouTube videos, Shorts, playlists, and MP3 audio"
  homepage "https://github.com/shin13/yt-archive-kit"

  depends_on macos: ">= :sonoma"
  depends_on arch: :arm64

  app "YTK.app"

  zap trash: [
    "~/Library/Application Support/YTK",
  ]

  caveats <<~EOS
    YTK releases are ad-hoc signed. If macOS Gatekeeper blocks the first launch, run:
      xattr -dr com.apple.quarantine /Applications/YTK.app
  EOS
end
CASK

if command -v ruby >/dev/null 2>&1; then
  ruby -c "${CASK_PATH}" >/dev/null
fi

ARCHIVE_SIZE="$(du -sh "${ARCHIVE_PATH}" | awk '{ print $1 }')"
echo ""
echo "Release artifacts ready:"
echo "  - ${ARCHIVE_PATH} (${ARCHIVE_SIZE})"
echo "  - ${CHECKSUM_PATH}"
echo "  - ${CASK_PATH}"
cat "${CHECKSUM_PATH}"
echo ""
echo "Next steps (after merging to main and tagging ${VERSION_TAG}):"
echo "  1. gh release create ${VERSION_TAG} \"${ARCHIVE_PATH}\" \"${CHECKSUM_PATH}\" --title \"YTK ${VERSION_TAG}\" --generate-notes"
echo "  2. Copy ${CASK_PATH} to Casks/ytk.rb in your Homebrew tap repo (e.g. shin13/homebrew-tap)"
