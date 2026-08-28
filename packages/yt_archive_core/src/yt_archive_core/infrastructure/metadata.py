# Path: packages/yt_archive_core/src/yt_archive_core/infrastructure/metadata.py
# Brief: Inspect source metadata through yt-dlp without downloading media.

"""yt-dlp metadata inspection adapter."""

from __future__ import annotations

import json
from typing import Any

from yt_archive_core.domain import MediaMetadata
from yt_archive_core.infrastructure.diagnostics import classify_failure
from yt_archive_core.ports import MetadataInspectionError, ProcessRunnerPort


class YtDlpMetadataInspector:
    """Resolve video or playlist metadata using a skip-download yt-dlp probe."""

    def __init__(self, runner: ProcessRunnerPort | None = None) -> None:
        """Initialize the inspector with an optional process runner."""
        from yt_archive_core.infrastructure.process import SubprocessRunner

        self._runner = runner or SubprocessRunner()

    def inspect(self, url: str, timeout_seconds: float | None = None) -> MediaMetadata:
        """Run yt-dlp metadata extraction without creating media files.

        Args:
            url: HTTP(S) source URL.
            timeout_seconds: Optional probe timeout.

        Returns:
            Metadata suitable for an archive preview.

        Raises:
            MetadataInspectionError: If yt-dlp fails or returns incomplete JSON.
            FileNotFoundError: If yt-dlp is unavailable.
        """
        result = self._runner.run(
            ["yt-dlp", "--dump-single-json", "--skip-download", "--no-warnings", url],
            timeout_seconds=timeout_seconds,
        )
        if result.returncode != 0:
            diagnostic = classify_failure(result.stderr, result.stdout, result.returncode)
            raise MetadataInspectionError(diagnostic.error_code, diagnostic.message)
        try:
            raw = json.loads(result.stdout)
        except json.JSONDecodeError as error:
            raise MetadataInspectionError("metadata_invalid", "yt-dlp returned invalid metadata JSON") from error
        if not isinstance(raw, dict):
            raise MetadataInspectionError("metadata_invalid", "yt-dlp metadata must be a JSON object")
        return _metadata_from_payload(raw)


def _metadata_from_payload(payload: dict[str, Any]) -> MediaMetadata:
    """Map yt-dlp JSON fields into the stable metadata model."""
    title = _text_value(payload.get("title"))
    channel = _text_value(payload.get("uploader")) or _text_value(payload.get("channel"))
    playlist = _text_value(payload.get("playlist_title"))
    if payload.get("_type") == "playlist":
        playlist = playlist or title
    item_count = _int_value(payload.get("n_entries"))
    if item_count is None and isinstance(payload.get("entries"), list):
        item_count = len(payload["entries"])
    if not title or not channel:
        raise MetadataInspectionError("metadata_invalid", "yt-dlp metadata is missing title or channel")
    try:
        return MediaMetadata(
            title=title,
            channel=channel,
            playlist=playlist,
            playlist_item_count=item_count,
        )
    except ValueError as error:
        raise MetadataInspectionError("metadata_invalid", str(error)) from error


def _text_value(value: object) -> str | None:
    """Return a non-blank string value from an untrusted JSON field."""
    return value.strip() if isinstance(value, str) and value.strip() else None


def _int_value(value: object) -> int | None:
    """Return a non-negative integer value from an untrusted JSON field."""
    if isinstance(value, int) and value >= 0:
        return value
    return None
