# Path: tests/integration/test_yt_dlp.py
# Brief: Verify the real yt-dlp contract against opt-in public fixtures.

"""Opt-in integration tests for the external yt-dlp contract."""

from __future__ import annotations

import os
from pathlib import Path

import pytest
from yt_archive_core.application import ArchiveService
from yt_archive_core.config import ArchiveConfig, PresetName, SubtitleConfig
from yt_archive_core.domain import ArchiveMode, ArchiveRequest, ArchiveStatus
from yt_archive_core.history import HistoryStore
from yt_archive_core.infrastructure.downloader import YtDlpDownloader

pytestmark = pytest.mark.integration


def _require_integration() -> None:
    """Skip external-service tests unless explicitly enabled."""
    if os.environ.get("YTAK_RUN_INTEGRATION") != "1":
        pytest.skip("set YTAK_RUN_INTEGRATION=1 to run real yt-dlp integration tests")


def _config(tmp_path: Path, preset: PresetName, mode: ArchiveMode) -> ArchiveConfig:
    """Build a minimal integration configuration without optional post-processing."""
    return ArchiveConfig(
        preset=preset,
        output_root=tmp_path / mode.value,
        archive_file=tmp_path / f"{mode.value}.archive",
        subtitle=SubtitleConfig(enabled=False),
        embed_thumbnail=False,
    )


def test_real_video_archive_resolves_an_available_format(tmp_path: Path) -> None:
    """The video preset reaches a real available video/audio format pair."""
    _require_integration()
    url = os.environ.get("YTAK_INTEGRATION_VIDEO_URL", "https://www.youtube.com/watch?v=jNQXAC9IVRw")
    request = ArchiveRequest(url, ArchiveMode.VIDEO, "video_720p")
    result = ArchiveService(
        YtDlpDownloader(),
        HistoryStore(tmp_path / "history.jsonl", tmp_path / "history.md"),
    ).run([request], _config(tmp_path, "video_720p", ArchiveMode.VIDEO))

    assert result.status is ArchiveStatus.SUCCEEDED
    assert result.items[0].output_paths
    assert all(path.exists() and path.stat().st_size > 0 for path in result.items[0].output_paths)


def test_real_audio_archive_is_idempotent(tmp_path: Path) -> None:
    """A real audio archive produces MP3 and the second run is skipped."""
    _require_integration()
    url = os.environ.get("YTAK_INTEGRATION_AUDIO_URL", "https://www.youtube.com/watch?v=jNQXAC9IVRw")
    request = ArchiveRequest(url, ArchiveMode.AUDIO, "audio_mp3")
    config = _config(tmp_path, "audio_mp3", ArchiveMode.AUDIO)
    service = ArchiveService(
        YtDlpDownloader(),
        HistoryStore(tmp_path / "history.jsonl", tmp_path / "history.md"),
    )

    first = service.run([request], config)
    second = service.run([request], config)

    assert first.status is ArchiveStatus.SUCCEEDED
    assert any(path.suffix == ".mp3" for path in first.items[0].output_paths)
    assert second.status is ArchiveStatus.SKIPPED
    assert second.exit_code == 0


def test_real_playlist_rerun_has_no_false_partial_failure(tmp_path: Path) -> None:
    """A playlist re-run does not fail solely because entries are archived."""
    _require_integration()
    url = os.environ.get(
        "YTAK_INTEGRATION_PLAYLIST_URL",
        "https://www.youtube.com/playlist?list=PLJV_el3uVTsMOzDAUQ0cj9oLqEnqTSBkl",
    )
    request = ArchiveRequest(url, ArchiveMode.AUDIO, "audio_mp3")
    config = _config(tmp_path, "audio_mp3", ArchiveMode.AUDIO)
    service = ArchiveService(
        YtDlpDownloader(),
        HistoryStore(tmp_path / "history.jsonl", tmp_path / "history.md"),
    )

    first = service.run([request], config)
    second = service.run([request], config)

    assert not first.has_failure
    assert not second.has_failure
    assert second.exit_code == 0
    assert all(item.status in {ArchiveStatus.SUCCEEDED, ArchiveStatus.SKIPPED} for item in second.items)
