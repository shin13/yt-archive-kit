from pathlib import Path

from yt_archive_core.queue import add_urls, load_queue, save_queue


def test_queue_deduplicates_and_preserves_order(tmp_path: Path):
    queue_file = tmp_path / "queue.json"

    assert add_urls(queue_file, [" https://example.com/a ", "https://example.com/a", ""]) == [
        "https://example.com/a"
    ]
    assert add_urls(queue_file, ["https://example.com/b", "https://example.com/a"]) == [
        "https://example.com/a",
        "https://example.com/b",
    ]


def test_missing_queue_is_empty(tmp_path: Path):
    assert load_queue(tmp_path / "missing.json") == []


def test_save_queue_creates_parent_directory(tmp_path: Path):
    queue_file = tmp_path / "nested" / "queue.json"
    save_queue(queue_file, ["https://example.com/a"])
    assert queue_file.exists()
