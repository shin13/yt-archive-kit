# Path: packages/yt_archive_core/src/yt_archive_core/queue.py
# Brief: Persist an ordered, deduplicated URL queue.

"""Persistent URL queue for local archiving workflows."""

from __future__ import annotations

import json
import os
import tempfile
from pathlib import Path
from typing import Literal

from pydantic import BaseModel, ConfigDict, ValidationError

QUEUE_SCHEMA_VERSION = 1


class QueueDocument(BaseModel):
    """Versioned persisted representation of the URL queue."""

    model_config = ConfigDict(extra="forbid")

    schema_version: Literal[1]
    items: list[str]


def _normalize_urls(urls: list[str]) -> list[str]:
    """Trim blank URLs and deduplicate them while preserving order."""
    return list(dict.fromkeys(url.strip() for url in urls if url.strip()))


def load_queue(path: Path) -> list[str]:
    """Load an ordered, unique URL queue from JSON."""
    if not path.exists():
        return []
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValueError(f"Queue file is not valid JSON: {path}") from error
    if isinstance(data, list):
        if not all(isinstance(item, str) for item in data):
            raise ValueError(f"Queue file must contain only string URLs: {path}")
        return _normalize_urls(data)
    try:
        document = QueueDocument.model_validate(data)
    except ValidationError as error:
        raise ValueError(
            f"Queue file must use schema_version={QUEUE_SCHEMA_VERSION} with an items list: {path}"
        ) from error
    return _normalize_urls(document.items)


def save_queue(path: Path, urls: list[str]) -> None:
    """Save an ordered, unique URL queue as readable JSON."""
    path.parent.mkdir(parents=True, exist_ok=True)
    document = QueueDocument(schema_version=QUEUE_SCHEMA_VERSION, items=_normalize_urls(urls))
    content = document.model_dump_json(indent=2) + "\n"
    with tempfile.NamedTemporaryFile("w", encoding="utf-8", dir=path.parent, delete=False) as temporary:
        temporary_path = Path(temporary.name)
        temporary.write(content)
        temporary.flush()
        os.fsync(temporary.fileno())
    os.replace(temporary_path, path)


def add_urls(path: Path, urls: list[str]) -> list[str]:
    """Append URLs to a queue and return the resulting queue."""
    current = load_queue(path)
    updated = current + urls
    save_queue(path, updated)
    return load_queue(path)
