# Path: packages/yt_archive_core/src/yt_archive_core/infrastructure/presence.py
# Brief: Resolve archived variant presence from canonical history and outputs.

"""Filesystem-backed archive presence adapter."""

from __future__ import annotations

from pathlib import Path

from yt_archive_core.domain import ArchiveVariant
from yt_archive_core.history import HistoryStore


class HistoryArchivePresence:
    """Determine archived variants from successful history with existing outputs."""

    def __init__(self, history_store: HistoryStore) -> None:
        """Initialize the presence adapter with the canonical history store."""
        self._history_store = history_store

    def is_archived(self, url: str, variant: ArchiveVariant) -> bool:
        """Return whether a successful matching attempt still has all outputs.

        Args:
            url: Original source URL to match exactly.
            variant: Selected output variant to match by mode and preset.

        Returns:
            ``True`` only when a matching succeeded record has at least one
            output path and every recorded output still exists.
        """
        for record in self._history_store.read():
            if (
                record.url == url
                and record.mode == variant.mode.value
                and record.preset == variant.preset
                and record.status == "succeeded"
                and record.output_paths
                and all(Path(path).exists() for path in record.output_paths)
            ):
                return True
        return False
