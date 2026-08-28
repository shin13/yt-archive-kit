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


def test_save_queue_writes_versioned_document(tmp_path: Path):
    """New queue writes use the versioned schema."""
    queue_file = tmp_path / "queue.json"
    save_queue(queue_file, ["https://example.com/a"])

    assert queue_file.read_text(encoding="utf-8") == (
        '{\n  "schema_version": 1,\n  "items": [\n    "https://example.com/a"\n  ]\n}\n'
    )


def test_load_queue_migrates_legacy_list_format(tmp_path: Path):
    """Legacy URL lists remain readable until the next write."""
    queue_file = tmp_path / "queue.json"
    queue_file.write_text('[" https://example.com/a ", "https://example.com/a"]', encoding="utf-8")

    assert load_queue(queue_file) == ["https://example.com/a"]


def test_load_queue_rejects_empty_file_with_actionable_error(tmp_path: Path):
    """An empty queue file is reported as invalid JSON."""
    queue_file = tmp_path / "queue.json"
    queue_file.write_text("", encoding="utf-8")

    try:
        load_queue(queue_file)
    except ValueError as error:
        assert str(error) == f"Queue file is not valid JSON: {queue_file}"
    else:
        raise AssertionError("load_queue should reject an empty queue file")


def test_load_queue_rejects_unknown_schema_version(tmp_path: Path):
    """Unsupported queue schema versions are rejected clearly."""
    queue_file = tmp_path / "queue.json"
    queue_file.write_text('{"schema_version": 2, "items": []}', encoding="utf-8")

    try:
        load_queue(queue_file)
    except ValueError as error:
        assert "schema_version=1" in str(error)
    else:
        raise AssertionError("load_queue should reject an unknown schema")
