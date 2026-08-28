# Path: tests/test_history.py
# Brief: Verify durable archive history and its human-readable view.

from contextlib import redirect_stdout
from datetime import UTC, datetime, timedelta
from io import StringIO
from pathlib import Path
from unittest.mock import patch
from uuid import uuid4

import pytest
from pydantic import ValidationError
from yt_archive_core.history import HistoryRecord, HistoryStore, TerminalStatus, records_as_json, render_markdown
from ytak_cli.__main__ import main as cli_main


def make_record(status: TerminalStatus = "succeeded") -> HistoryRecord:
    """Build a valid history record for tests."""
    started_at = datetime(2026, 1, 1, tzinfo=UTC)
    return HistoryRecord(
        job_id=uuid4(),
        item_id=uuid4(),
        url="https://example.com/video",
        mode="video",
        preset="video_720p",
        status=status,
        output_paths=["/tmp/archive/video.mp4"] if status == "succeeded" else [],
        started_at=started_at,
        finished_at=started_at + timedelta(seconds=1),
    )


def test_history_store_appends_jsonl_and_materializes_markdown(tmp_path: Path):
    """Each append persists JSONL and refreshes Markdown."""
    store = HistoryStore(tmp_path / "history.jsonl", tmp_path / "history.md")
    first = make_record()
    second = make_record("failed")

    store.append(first)
    store.append(second)

    records = store.read()
    assert records == [first, second]
    assert len((tmp_path / "history.jsonl").read_text(encoding="utf-8").splitlines()) == 2
    markdown = (tmp_path / "history.md").read_text(encoding="utf-8")
    assert "# Archive History" in markdown
    assert str(second.attempt_id) in markdown
    assert "failed" in markdown


def test_history_store_append_many_materializes_once(tmp_path: Path):
    """Batch persistence refreshes the Markdown view only once."""
    store = HistoryStore(tmp_path / "history.jsonl", tmp_path / "history.md")
    records = [make_record(), make_record("failed")]

    with patch.object(store, "materialize_markdown", wraps=store.materialize_markdown) as materialize:
        store.append_many(records)

    assert materialize.call_count == 1
    assert store.read() == records


def test_history_store_limit_returns_most_recent_records(tmp_path: Path):
    """The limit applies to the most recent records."""
    store = HistoryStore(tmp_path / "history.jsonl")
    records = [make_record() for _ in range(3)]
    for record in records:
        store.append(record)

    assert store.read(limit=2) == records[-2:]
    assert store.read(limit=0) == []


def test_history_record_rejects_blank_url():
    """A history record must preserve a meaningful source URL."""
    record = make_record()
    data = record.model_dump(mode="python")
    data["url"] = "   "
    with pytest.raises(ValidationError):
        HistoryRecord(**data)


def test_history_record_rejects_finished_before_started():
    """Terminal history cannot finish before the attempt starts."""
    record = make_record()
    data = record.model_dump(mode="python")
    data["finished_at"] = record.started_at - timedelta(seconds=1)
    with pytest.raises(ValidationError):
        HistoryRecord(**data)


def test_render_markdown_empty_history():
    """Empty history has a clear human-readable representation."""
    assert render_markdown([]) == "# Archive History\n\nNo archive history.\n"


def test_records_as_json_is_a_json_array():
    """CLI JSON output is machine-readable as one JSON array."""
    output = records_as_json([make_record()])
    assert '"status": "succeeded"' in output
    assert output.endswith("\n")


def test_cli_history_json_reads_local_history(tmp_path: Path):
    """The history CLI renders persisted records without network access."""
    store = HistoryStore(tmp_path / "history.jsonl", tmp_path / "history.md")
    store.append(make_record())
    output = StringIO()

    with (
        patch("ytak_cli.__main__._history_paths", return_value=(store.jsonl_path, store.markdown_path)),
        redirect_stdout(output),
    ):
        exit_code = cli_main(["history", "--format", "json"])

    assert exit_code == 0
    assert str(store.read()[0].attempt_id) in output.getvalue()
