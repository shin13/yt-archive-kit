# Path: packages/yt_archive_core/src/yt_archive_core/ports.py
# Brief: Define replaceable boundaries for external process execution.

"""Ports used by application and infrastructure adapters."""

from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path
from typing import Literal, Protocol

from yt_archive_core.config import ArchiveConfig
from yt_archive_core.domain import ArchiveRequest, ArchiveVariant, MediaMetadata

ProcessEvent = Literal["started", "completed", "skipped"]


@dataclass(frozen=True, slots=True)
class ProcessResult:
    """Capture the observable result of an external process."""

    returncode: int
    stdout: str
    stderr: str
    output_paths: tuple[Path, ...] = ()
    archive_skipped: bool = False
    item_results: tuple[ProcessItemResult, ...] = ()


@dataclass(frozen=True, slots=True)
class ProcessItemResult:
    """Capture one item-level observation from a downloader process."""

    url: str
    returncode: int
    stdout: str = ""
    stderr: str = ""
    output_paths: tuple[Path, ...] = ()
    archive_skipped: bool = False
    partial_failure: bool = False
    playlist_index: int | None = None
    playlist_item_count: int | None = None
    event: ProcessEvent = "completed"


class ProcessTimeoutError(TimeoutError):
    """Indicate that an external process exceeded its timeout."""


class ProcessCancelledError(Exception):
    """Indicate that execution was interrupted by cancellation."""


class MetadataInspectionError(RuntimeError):
    """Indicate that an adapter could not resolve URL metadata."""

    def __init__(self, error_code: str, message: str) -> None:
        """Initialize an inspection failure with stable user-facing details."""
        super().__init__(message)
        self.error_code = error_code
        self.message = message


class MetadataInspectorPort(Protocol):
    """Resolve source metadata without owning archive policy."""

    def inspect(self, url: str, timeout_seconds: float | None = None) -> MediaMetadata:
        """Inspect one URL and return metadata needed by the preview.

        Args:
            url: HTTP(S) source URL.
            timeout_seconds: Optional inspection timeout.

        Returns:
            Resolved media metadata.

        Raises:
            MetadataInspectionError: If the source cannot be inspected.
        """
        ...


class ArchivePresencePort(Protocol):
    """Check whether a source variant is already represented in an archive."""

    def is_archived(self, url: str, variant: ArchiveVariant) -> bool:
        """Return whether the exact source variant is already archived."""
        ...


class ProcessRunnerPort(Protocol):
    """Run an argument list without shell interpretation."""

    def run(self, command: list[str], timeout_seconds: float | None = None, cwd: Path | None = None) -> ProcessResult:
        """Run a process and capture its result.

        Args:
            command: Executable and arguments, without shell interpolation.
            timeout_seconds: Optional process timeout.
            cwd: Optional process working directory.

        Returns:
            Captured process result.

        Raises:
            FileNotFoundError: If the executable is unavailable.
            ProcessTimeoutError: If the process exceeds the timeout.
            ProcessCancelledError: If execution is cancelled.
        """
        ...


class DownloaderPort(Protocol):
    """Execute one validated archive request."""

    def download(self, request: ArchiveRequest, config: ArchiveConfig) -> ProcessResult:
        """Run a downloader for one request."""
        ...
