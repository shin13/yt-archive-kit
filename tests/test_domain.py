# Path: tests/test_domain.py
# Brief: Verify archive request validation and job status aggregation.

from datetime import UTC, datetime, timedelta
from pathlib import Path
from typing import TypedDict

import pytest
from yt_archive_core.domain import (
    ArchiveItemPlan,
    ArchiveItemResult,
    ArchiveJobResult,
    ArchiveMode,
    ArchiveRequest,
    ArchiveStatus,
    ArchiveVariant,
    InspectionResult,
    InspectionStatus,
    MediaMetadata,
)


class RequestKwargs(TypedDict, total=False):
    """Typed values used to construct an archive request."""

    url: str
    mode: ArchiveMode
    preset: str
    output_root: Path
    archive_file: Path
    timeout_seconds: float
    dry_run: bool


@pytest.fixture
def request_kwargs() -> RequestKwargs:
    """Return valid archive request values."""
    return {
        "url": "https://example.com/video",
        "mode": ArchiveMode.VIDEO,
        "preset": "video_720p",
    }


def make_result(status: ArchiveStatus) -> ArchiveItemResult:
    """Build a valid terminal result for aggregation tests."""
    started_at = datetime(2026, 1, 1, tzinfo=UTC)
    return ArchiveItemResult(
        url="https://example.com/video",
        mode=ArchiveMode.VIDEO,
        preset="video_720p",
        status=status,
        started_at=started_at,
        finished_at=started_at + timedelta(seconds=1),
    )


def test_archive_request_accepts_http_and_https(request_kwargs: RequestKwargs):
    """HTTP(S) URLs are accepted without changing the original value."""
    request = ArchiveRequest(**request_kwargs)
    assert request.url == "https://example.com/video"


def test_archive_request_rejects_non_http_url(request_kwargs: RequestKwargs):
    """Local paths and non-HTTP schemes are rejected."""
    with pytest.raises(ValueError, match=r"HTTP\(S\)"):
        ArchiveRequest(**{**request_kwargs, "url": "file:///tmp/video.mp4"})


def test_empty_job_has_no_failure_and_zero_exit_code():
    """An empty queue is an explicit no-op rather than a failed job."""
    result = ArchiveJobResult.from_items([])
    assert result.status is ArchiveStatus.EMPTY
    assert not result.has_failure
    assert result.exit_code == 0


def test_mixed_success_and_failure_is_partial():
    """Mixed terminal outcomes produce a partial job and nonzero exit code."""
    result = ArchiveJobResult.from_items([make_result(ArchiveStatus.SUCCEEDED), make_result(ArchiveStatus.FAILED)])
    assert result.status is ArchiveStatus.PARTIAL
    assert result.has_failure
    assert result.exit_code == 1


def test_all_skipped_is_skipped():
    """A job containing only archive skips is not reported as downloaded."""
    result = ArchiveJobResult.from_items([make_result(ArchiveStatus.SKIPPED)])
    assert result.status is ArchiveStatus.SKIPPED
    assert not result.has_failure
    assert result.exit_code == 0


def test_success_and_skipped_items_are_a_successful_job():
    """A repeat run with both new and archived items is successful."""
    result = ArchiveJobResult.from_items([make_result(ArchiveStatus.SUCCEEDED), make_result(ArchiveStatus.SKIPPED)])

    assert result.status is ArchiveStatus.SUCCEEDED
    assert not result.has_failure
    assert result.exit_code == 0


def test_job_result_exposes_status_counts():
    """Job results expose counts needed by CLI and adapters."""
    result = ArchiveJobResult.from_items([make_result(ArchiveStatus.SUCCEEDED), make_result(ArchiveStatus.FAILED)])

    assert result.counts_by_status == {ArchiveStatus.SUCCEEDED: 1, ArchiveStatus.FAILED: 1}


def test_item_result_rejects_negative_playlist_count():
    """Playlist metadata cannot contain a negative item count."""
    started_at = datetime(2026, 1, 1, tzinfo=UTC)
    with pytest.raises(ValueError, match="playlist_item_count"):
        ArchiveItemResult(
            url="https://example.com/video",
            mode=ArchiveMode.VIDEO,
            preset="video_720p",
            status=ArchiveStatus.SUCCEEDED,
            started_at=started_at,
            finished_at=started_at + timedelta(seconds=1),
            playlist_item_count=-1,
        )


def test_inspection_result_contains_resolved_media_metadata():
    """A successful inspection exposes metadata needed by the macOS preview."""
    result = InspectionResult(
        url="https://example.com/video",
        status=InspectionStatus.SUCCEEDED,
        metadata=MediaMetadata(title="Example", channel="Channel"),
    )

    assert result.metadata.title == "Example"
    assert result.metadata.channel == "Channel"
    assert result.status is InspectionStatus.SUCCEEDED


def test_archive_item_plan_requires_unique_selected_variants():
    """A queue item cannot contain duplicate output variants."""
    video = ArchiveVariant(mode=ArchiveMode.VIDEO, preset="video_720p")

    with pytest.raises(ValueError, match="unique"):
        ArchiveItemPlan(
            url="https://example.com/video",
            variants=(video, video),
        )


def test_archive_item_plan_requires_at_least_one_variant():
    """A queue item must keep at least one output selected."""
    with pytest.raises(ValueError, match="at least one"):
        ArchiveItemPlan(url="https://example.com/video", variants=())
