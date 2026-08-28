# Path: tests/test_cli.py
# Brief: Verify concise CLI validation errors and archive previews.

from pathlib import Path
from unittest.mock import patch

from ytak_cli.__main__ import main


def test_archive_invalid_url_returns_concise_error(tmp_path: Path, capsys):
    """Malformed queue URLs return validation failure instead of traceback."""
    queue_file = tmp_path / "queue.json"
    queue_file.write_text('["file:///tmp/video.mp4"]', encoding="utf-8")

    exit_code = main(["--queue-file", str(queue_file), "archive", "--preset", "video_720p"])

    captured = capsys.readouterr()
    assert exit_code == 2
    assert captured.out == ""
    assert captured.err.startswith("Error: ")
    assert "Traceback" not in captured.err


def test_history_negative_limit_returns_concise_error(tmp_path: Path, capsys):
    """Invalid history limits return a CLI error instead of a traceback."""
    history_jsonl = tmp_path / "history.jsonl"
    history_md = tmp_path / "history.md"
    with patch("ytak_cli.__main__._history_paths", return_value=(history_jsonl, history_md)):
        exit_code = main(["history", "--limit", "-1"])

    captured = capsys.readouterr()
    assert exit_code == 2
    assert captured.out == ""
    assert captured.err.startswith("Error: ")
    assert "Traceback" not in captured.err