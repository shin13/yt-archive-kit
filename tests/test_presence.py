# Path: tests/test_presence.py
# Brief: Verify history-backed archive presence decisions.

from datetime import UTC, datetime, timedelta
from pathlib import Path
from uuid import uuid4

from yt_archive_core.domain import ArchiveMode, ArchiveVariant
from yt_archive_core.history import HistoryRecord, HistoryStore
from yt_archive_core.infrastructure.presence import HistoryArchivePresence


def make_record(output_path: Path, *, status: str = "succeeded") -> HistoryRecord:
    """Build a history record for one archive presence test."""
    started_at = datetime(2026, 1, 1, tzinfo=UTC)
    return HistoryRecord(
        job_id=uuid4(),
        item_id=uuid4(),
        url="https://example.com/video",
        mode="video",
        preset="video_720p",
        status=status,  # type: ignore[arg-type]
        output_paths=[str(output_path)] if status == "succeeded" else [],
        started_at=started_at,
        finished_at=started_at + timedelta(seconds=1),
    )


def test_history_presence_requires_matching_success_and_existing_output(tmp_path: Path) -> None:
    """Presence matches the exact variant only while its output exists."""
    output_path = tmp_path / "video.mp4"
    output_path.touch()
    store = HistoryStore(tmp_path / "history.jsonl")
    store.append(make_record(output_path))
    presence = HistoryArchivePresence(store)

    assert presence.is_archived("https://example.com/video", ArchiveVariant(ArchiveMode.VIDEO, "video_720p")) is True
    assert presence.is_archived("https://example.com/video", ArchiveVariant(ArchiveMode.AUDIO, "audio_mp3")) is False


def test_history_presence_ignores_missing_output_and_non_success(tmp_path: Path) -> None:
    """Missing outputs and skipped attempts do not block a new archive."""
    store = HistoryStore(tmp_path / "history.jsonl")
    store.append(make_record(tmp_path / "missing.mp4"))
    store.append(make_record(tmp_path / "skipped.mp4", status="skipped"))
    presence = HistoryArchivePresence(store)

    assert presence.is_archived("https://example.com/video", ArchiveVariant(ArchiveMode.VIDEO, "video_720p")) is False
