# Path: packages/yt_archive_core/src/yt_archive_core/infrastructure/item_parser.py
# Brief: Parse structured item observations emitted by a downloader.

"""Structured downloader item observation parsing."""

from __future__ import annotations

import re
from pathlib import Path

from yt_archive_core.ports import ProcessEvent, ProcessItemResult

_ITEM_PREFIXES: dict[str, ProcessEvent] = {
    "YTAK_ITEM\t": "completed",
    "YTAK_ITEM_START\t": "started",
}
_ARCHIVE_SKIP_RE = re.compile(
    r"^\[download\]\s+([^:]+):\s+.*has already been recorded in the archive\s*$", re.IGNORECASE
)


def parse_item_observations(stdout: str) -> tuple[ProcessItemResult, ...]:
    """Parse structured item lines and archive-skip messages from mixed output.

    Args:
        stdout: Captured downloader stdout, potentially containing progress text.

    Returns:
        Parsed item observations in emission order. Invalid or unrelated lines
        are ignored so ordinary yt-dlp output remains compatible.
    """
    observations: list[ProcessItemResult] = []
    for line in stdout.splitlines():
        skip_match = _ARCHIVE_SKIP_RE.match(line.strip())
        if skip_match:
            observations.append(
                ProcessItemResult(
                    url=f"https://www.youtube.com/watch?v={skip_match.group(1)}",
                    returncode=0,
                    archive_skipped=True,
                    event="skipped",
                )
            )
            continue
        prefix = next((prefix for prefix in _ITEM_PREFIXES if line.startswith(prefix)), None)
        if prefix is None:
            continue
        event = _ITEM_PREFIXES[prefix]
        fields = line[len(prefix) :].split("\t")
        if len(fields) != 4 or not fields[0]:
            continue
        observations.append(
            ProcessItemResult(
                url=fields[0],
                returncode=0 if event == "completed" else -1,
                output_paths=(Path(fields[1]),) if event == "completed" and fields[1] else (),
                playlist_index=_parse_optional_int(fields[2]),
                playlist_item_count=_parse_optional_int(fields[3]),
                event=event,
            )
        )
    return tuple(observations)


def _parse_optional_int(value: str) -> int | None:
    """Parse a positive integer metadata field, treating placeholders as absent."""
    try:
        parsed = int(value)
    except ValueError:
        return None
    return parsed if parsed > 0 else None
