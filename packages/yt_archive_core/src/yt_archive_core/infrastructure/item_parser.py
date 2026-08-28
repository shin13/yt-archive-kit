# Path: packages/yt_archive_core/src/yt_archive_core/infrastructure/item_parser.py
# Brief: Parse structured item observations emitted by a downloader.

"""Structured downloader item observation parsing."""

from __future__ import annotations

import json
from pathlib import Path

from yt_archive_core.ports import ProcessItemResult

_ITEM_PREFIX = "YTAK_ITEM\t"


def parse_item_observations(stdout: str) -> tuple[ProcessItemResult, ...]:
    """Parse valid ``YTAK_ITEM`` JSON lines from mixed downloader output.

    Args:
        stdout: Captured downloader stdout, potentially containing progress text.

    Returns:
        Parsed item observations in emission order. Invalid or unrelated lines
        are ignored so ordinary yt-dlp output remains compatible.
    """
    observations: list[ProcessItemResult] = []
    for line in stdout.splitlines():
        if not line.startswith(_ITEM_PREFIX):
            continue
        payload_text = line[len(_ITEM_PREFIX) :]
        try:
            payload = json.loads(payload_text)
            observations.append(
                ProcessItemResult(
                    url=str(payload["url"]),
                    returncode=int(payload.get("returncode", 0)),
                    stdout=str(payload.get("stdout", "")),
                    stderr=str(payload.get("stderr", "")),
                    output_paths=tuple(Path(path) for path in payload.get("output_paths", [])),
                    archive_skipped=bool(payload.get("archive_skipped", False)),
                    playlist_index=_parse_optional_int(str(payload.get("playlist_index", ""))),
                    playlist_item_count=_parse_optional_int(str(payload.get("playlist_item_count", ""))),
                )
            )
        except (KeyError, TypeError, ValueError, json.JSONDecodeError):
            fields = payload_text.split("\t")
            if len(fields) == 2 and fields[0] and fields[1]:
                observations.append(ProcessItemResult(url=fields[0], returncode=0, output_paths=(Path(fields[1]),)))
            elif len(fields) == 4 and fields[0] and fields[1]:
                observations.append(
                    ProcessItemResult(
                        url=fields[0],
                        returncode=0,
                        output_paths=(Path(fields[1]),),
                        playlist_index=_parse_optional_int(fields[2]),
                        playlist_item_count=_parse_optional_int(fields[3]),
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
