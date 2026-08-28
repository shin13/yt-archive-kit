# Path: tests/test_cli.py
# Brief: Verify concise CLI validation errors and archive previews.

import os
import signal
import subprocess
import sys
import time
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
    assert captured.err == "Error: queue item 1 is invalid: url must use an HTTP(S) scheme and include a host\n"
    assert "Traceback" not in captured.err


def test_archive_history_os_error_returns_concise_error(tmp_path: Path, capsys):
    """Archive history I/O errors do not leak a traceback."""
    queue_file = tmp_path / "queue.json"
    queue_file.write_text("[]", encoding="utf-8")
    with patch("ytak_cli.__main__._history_paths", side_effect=OSError("history unavailable")):
        exit_code = main(["--queue-file", str(queue_file), "archive", "--preset", "video_720p"])

    captured = capsys.readouterr()
    assert exit_code == 2
    assert captured.out == ""
    assert captured.err == "Error: history unavailable\n"


def test_archive_keyboard_interrupt_returns_cancelled_exit_code(tmp_path: Path, capsys):
    """User interruption returns standard cancellation exit code."""
    queue_file = tmp_path / "queue.json"
    queue_file.write_text("[]", encoding="utf-8")
    with patch("ytak_cli.__main__.ArchiveService.run", side_effect=KeyboardInterrupt):
        exit_code = main(["--queue-file", str(queue_file), "archive", "--preset", "video_720p"])

    captured = capsys.readouterr()
    assert exit_code == 130
    assert captured.err == "Error: archive cancelled by user\n"


def test_archive_ctrl_c_cancels_real_cli_subprocess_without_network(tmp_path: Path):
    """A real CLI process maps SIGINT during fake download to cancellation."""
    queue_file = tmp_path / "queue.json"
    queue_file.write_text('{"schema_version": 1, "items": ["https://example.com/video"]}\n', encoding="utf-8")
    fake_bin = tmp_path / "bin"
    fake_bin.mkdir()
    fake_downloader = fake_bin / "yt-dlp"
    fake_downloader.write_text(f"#!{sys.executable}\nimport time\ntime.sleep(30)\n", encoding="utf-8")
    fake_downloader.chmod(0o755)
    environment = os.environ.copy()
    environment["PATH"] = f"{fake_bin}{os.pathsep}{environment['PATH']}"
    environment["HOME"] = str(tmp_path / "home")
    environment["YTAK_DATA_HOME"] = str(tmp_path / "ytak-data")

    process = subprocess.Popen(
        [
            sys.executable,
            "-m",
            "ytak_cli",
            "--queue-file",
            str(queue_file),
            "archive",
            "--preset",
            "video_720p",
            "--output",
            str(tmp_path / "output"),
        ],
        env=environment,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        text=True,
    )
    time.sleep(0.2)
    process.send_signal(signal.SIGINT)
    stdout, stderr = process.communicate(timeout=10)

    assert process.returncode == 1
    assert "cancelled" in stdout
    assert stderr == ""
    history = tmp_path / "ytak-data" / "history.jsonl"
    assert '"status":"cancelled"' in history.read_text(encoding="utf-8")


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


def test_history_malformed_json_returns_concise_error(tmp_path: Path, capsys):
    """Malformed JSONL records return a CLI error instead of a traceback."""
    history_jsonl = tmp_path / "history.jsonl"
    history_md = tmp_path / "history.md"
    history_jsonl.write_text("not-json\n", encoding="utf-8")

    with patch("ytak_cli.__main__._history_paths", return_value=(history_jsonl, history_md)):
        exit_code = main(["history"])

    captured = capsys.readouterr()
    assert exit_code == 2
    assert captured.out == ""
    assert captured.err.startswith("Error: Invalid history record at line 1:")
    assert "Traceback" not in captured.err


def test_history_read_os_error_returns_concise_error(tmp_path: Path, capsys):
    """Unreadable history files return a CLI error instead of a traceback."""
    history_jsonl = tmp_path / "history.jsonl"
    history_md = tmp_path / "history.md"
    with (
        patch("ytak_cli.__main__._history_paths", return_value=(history_jsonl, history_md)),
        patch("ytak_cli.__main__.HistoryStore.read", side_effect=OSError("history unavailable")),
    ):
        exit_code = main(["history"])

    captured = capsys.readouterr()
    assert exit_code == 2
    assert captured.out == ""
    assert captured.err == "Error: history unavailable\n"
    assert "Traceback" not in captured.err


def test_list_malformed_queue_returns_concise_error(tmp_path: Path, capsys):
    """Malformed queue files return a CLI error instead of a traceback."""
    queue_file = tmp_path / "queue.json"
    queue_file.write_text("not-json\n", encoding="utf-8")

    exit_code = main(["--queue-file", str(queue_file), "list"])

    captured = capsys.readouterr()
    assert exit_code == 2
    assert captured.out == ""
    assert captured.err.startswith("Error: Queue file is not valid JSON:")
    assert "Traceback" not in captured.err


def test_paths_prints_runtime_locations(tmp_path: Path, monkeypatch, capsys):
    """The paths command makes hidden local storage discoverable."""
    monkeypatch.setenv("YTAK_DATA_HOME", str(tmp_path / "data"))

    exit_code = main(["--queue-file", str(tmp_path / "queue.json"), "paths"])

    captured = capsys.readouterr()
    assert exit_code == 0
    assert f"data_root: {tmp_path / 'data'}" in captured.out
    assert f"queue: {tmp_path / 'queue.json'}" in captured.out
    assert f"history_jsonl: {tmp_path / 'data' / 'history.jsonl'}" in captured.out
    assert captured.err == ""
