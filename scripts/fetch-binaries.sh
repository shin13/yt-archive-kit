#!/usr/bin/env bash
# Path: scripts/fetch-binaries.sh
# Brief: Download and strictly verify standalone yt-dlp_macos, QuickJS-NG (qjs), and static arm64 ffmpeg/ffprobe binaries.

set -euo pipefail

if [[ "$(uname -m)" != "arm64" ]]; then
  echo "ERROR: scripts/fetch-binaries.sh currently bundles arm64 macOS binaries (detected $(uname -m))." >&2
  exit 1
fi

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT_DIR="${ROOT_DIR}/vendor/bin"
TMP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/ytk-binaries.XXXXXX")"
trap 'rm -rf "${TMP_DIR}"' EXIT

CURL_FLAGS=(--proto '=https' --tlsv1.2 -fL --retry 3)

FORCE=0
if [[ "${1:-}" == "--force" ]]; then
  FORCE=1
fi

mkdir -p "${OUT_DIR}"

verify_no_non_system_dylibs() {
  local binary="$1"
  if otool -L "${binary}" | grep -qE '(/opt/homebrew|/usr/local)'; then
    echo "ERROR: ${binary} links to non-system libraries:" >&2
    otool -L "${binary}" >&2
    exit 1
  fi
}

if [[ "${FORCE}" -eq 1 || ! -x "${OUT_DIR}/yt-dlp" ]]; then
  echo "==> Fetching latest standalone yt-dlp_macos and SHA2-256SUMS (single release snapshot)..."
  curl "${CURL_FLAGS[@]}" -sS -o "${TMP_DIR}/ytdlp-release.json" \
    "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest"

  YTDLP_BIN_URL="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); a=[x for x in d["assets"] if x["name"]=="yt-dlp_macos"][0]; print(a["browser_download_url"])' "${TMP_DIR}/ytdlp-release.json")"
  YTDLP_SUM_URL="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); a=[x for x in d["assets"] if x["name"]=="SHA2-256SUMS"][0]; print(a["browser_download_url"])' "${TMP_DIR}/ytdlp-release.json")"

  curl "${CURL_FLAGS[@]}" -o "${TMP_DIR}/yt-dlp_macos" "${YTDLP_BIN_URL}"
  curl "${CURL_FLAGS[@]}" -sS -o "${TMP_DIR}/SHA2-256SUMS" "${YTDLP_SUM_URL}"

  EXPECTED_YTDLP_SHA="$(awk '{ gsub(/^\*/, "", $2); if ($2 == "yt-dlp_macos") print tolower($1) }' "${TMP_DIR}/SHA2-256SUMS")"
  if [[ ! "${EXPECTED_YTDLP_SHA}" =~ ^[0-9a-f]{64}$ ]]; then
    echo "ERROR: Invalid or missing yt-dlp_macos SHA-256 entry in SHA2-256SUMS" >&2
    exit 1
  fi
  ACTUAL_YTDLP_SHA="$(shasum -a 256 "${TMP_DIR}/yt-dlp_macos" | awk '{ print tolower($1) }')"
  if [[ "${EXPECTED_YTDLP_SHA}" != "${ACTUAL_YTDLP_SHA}" ]]; then
    echo "ERROR: yt-dlp_macos SHA-256 mismatch! expected=${EXPECTED_YTDLP_SHA} actual=${ACTUAL_YTDLP_SHA}" >&2
    exit 1
  fi

  chmod 755 "${TMP_DIR}/yt-dlp_macos"
  verify_no_non_system_dylibs "${TMP_DIR}/yt-dlp_macos"
  install -m 755 "${TMP_DIR}/yt-dlp_macos" "${OUT_DIR}/yt-dlp"
  echo "    Verified yt-dlp_macos SHA-256: ${ACTUAL_YTDLP_SHA}"
else
  echo "==> Keeping existing ${OUT_DIR}/yt-dlp (pass --force to re-download)"
fi

if [[ "${FORCE}" -eq 1 || ! -x "${OUT_DIR}/qjs" ]]; then
  echo "==> Fetching latest lightweight QuickJS-NG (qjs-darwin-arm64)..."
  curl "${CURL_FLAGS[@]}" -sS -o "${TMP_DIR}/qjs-release.json" \
    "https://api.github.com/repos/quickjs-ng/quickjs/releases/latest"

  QJS_URL="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); a=[x for x in d["assets"] if x["name"]=="qjs-darwin-arm64"][0]; print(a["browser_download_url"])' "${TMP_DIR}/qjs-release.json")"
  QJS_DIGEST="$(python3 -c 'import json,sys; d=json.load(open(sys.argv[1])); a=[x for x in d["assets"] if x["name"]=="qjs-darwin-arm64"][0]; print((a.get("digest") or "").removeprefix("sha256:").lower())' "${TMP_DIR}/qjs-release.json")"

  if [[ ! "${QJS_DIGEST}" =~ ^[0-9a-f]{64}$ ]]; then
    echo "ERROR: Missing valid 64-hex SHA-256 digest for qjs-darwin-arm64 in GitHub release metadata" >&2
    exit 1
  fi

  curl "${CURL_FLAGS[@]}" -o "${TMP_DIR}/qjs" "${QJS_URL}"
  ACTUAL_QJS_SHA="$(shasum -a 256 "${TMP_DIR}/qjs" | awk '{ print tolower($1) }')"
  if [[ "${QJS_DIGEST}" != "${ACTUAL_QJS_SHA}" ]]; then
    echo "ERROR: qjs-darwin-arm64 SHA-256 mismatch! expected=${QJS_DIGEST} actual=${ACTUAL_QJS_SHA}" >&2
    exit 1
  fi

  chmod 755 "${TMP_DIR}/qjs"
  verify_no_non_system_dylibs "${TMP_DIR}/qjs"
  install -m 755 "${TMP_DIR}/qjs" "${OUT_DIR}/qjs"
  echo "    Verified standalone qjs (SHA-256: ${ACTUAL_QJS_SHA})"
else
  echo "==> Keeping existing ${OUT_DIR}/qjs (pass --force to re-download)"
fi

fetch_static_ffmpeg_tool() {
  local tool="$1"
  if [[ "${FORCE}" -eq 0 && -x "${OUT_DIR}/${tool}" ]]; then
    echo "==> Keeping existing ${OUT_DIR}/${tool} (pass --force to re-download)"
    return
  fi

  echo "==> Fetching static macOS arm64 ${tool}..."
  local resolved_url
  resolved_url="$(curl "${CURL_FLAGS[@]}" -o "${TMP_DIR}/${tool}.zip" -w '%{url_effective}' \
    "https://ffmpeg.martin-riedl.de/redirect/latest/macos/arm64/release/${tool}.zip")"
  curl "${CURL_FLAGS[@]}" -sS -o "${TMP_DIR}/${tool}.zip.sha256" "${resolved_url}.sha256"

  local expected_sha actual_sha
  expected_sha="$(awk '{ print tolower($1) }' "${TMP_DIR}/${tool}.zip.sha256" | head -n 1)"
  actual_sha="$(shasum -a 256 "${TMP_DIR}/${tool}.zip" | awk '{ print tolower($1) }')"
  if [[ ! "${expected_sha}" =~ ^[0-9a-f]{64}$ || "${expected_sha}" != "${actual_sha}" ]]; then
    echo "ERROR: ${tool}.zip SHA-256 mismatch! expected=${expected_sha} actual=${actual_sha}" >&2
    exit 1
  fi

  unzip -q -o "${TMP_DIR}/${tool}.zip" -d "${TMP_DIR}/${tool}-extract"
  local extracted
  extracted="$(find "${TMP_DIR}/${tool}-extract" -type f -name "${tool}" | head -n 1)"
  if [[ -z "${extracted}" ]]; then
    echo "ERROR: ${tool} binary not found inside archive" >&2
    exit 1
  fi

  chmod 755 "${extracted}"
  verify_no_non_system_dylibs "${extracted}"
  install -m 755 "${extracted}" "${OUT_DIR}/${tool}"
  echo "    Verified static ${tool} (SHA-256: ${actual_sha})"
}

fetch_static_ffmpeg_tool "ffmpeg"
fetch_static_ffmpeg_tool "ffprobe"

xattr -dr com.apple.quarantine "${OUT_DIR}" 2>/dev/null || true

echo "==> Smoke testing downloaded standalone binaries with empty PATH..."
echo -n "    yt-dlp:  "; env -i PATH=/usr/bin:/bin "${OUT_DIR}/yt-dlp" --version
echo -n "    qjs:     "; env -i PATH=/usr/bin:/bin "${OUT_DIR}/qjs" -e 'console.log("QuickJS-NG OK")'
echo -n "    ffmpeg:  "; env -i PATH=/usr/bin:/bin "${OUT_DIR}/ffmpeg" -version | head -n 1
echo -n "    ffprobe: "; env -i PATH=/usr/bin:/bin "${OUT_DIR}/ffprobe" -version | head -n 1
echo "Done! Binaries ready in ${OUT_DIR}"
