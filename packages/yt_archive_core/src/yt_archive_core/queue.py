# Path: packages/yt_archive_core/src/yt_archive_core/queue.py
# Brief: Persist an ordered, deduplicated URL queue.

"""Persistent URL queue for local archiving workflows."""

from __future__ import annotations

import json
from pathlib import Path


def load_queue(path: Path) -> list[str]:
    """Load an ordered, unique URL queue from JSON."""
    if not path.exists():
        return []
    data = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(data, list) or not all(isinstance(item, str) for item in data):
        raise ValueError(f"Queue file must contain a JSON list of strings: {path}")
    return list(dict.fromkeys(item.strip() for item in data if item.strip()))


def save_queue(path: Path, urls: list[str]) -> None:
    """Save an ordered, unique URL queue as readable JSON."""
    path.parent.mkdir(parents=True, exist_ok=True)
    unique_urls = list(dict.fromkeys(url.strip() for url in urls if url.strip()))
    path.write_text(json.dumps(unique_urls, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def add_urls(path: Path, urls: list[str]) -> list[str]:
    """Append URLs to a queue and return the resulting queue."""
    current = load_queue(path)
    updated = current + urls
    save_queue(path, updated)
    return load_queue(path)
