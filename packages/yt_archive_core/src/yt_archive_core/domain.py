# Path: packages/yt_archive_core/src/yt_archive_core/domain.py
# Brief: Define framework-independent archive requests and result contracts.

"""Stable domain contracts for archive jobs."""

from __future__ import annotations

from collections.abc import Mapping
from dataclasses import dataclass, field
from datetime import UTC, datetime
from enum import StrEnum
from pathlib import Path
from urllib.parse import urlsplit
from uuid import UUID, uuid4


class ArchiveMode(StrEnum):
    """Supported archive output modes."""

    VIDEO = "video"
    AUDIO = "audio"


class ArchiveStatus(StrEnum):
    """Lifecycle and terminal statuses for archive work."""

    PENDING = "pending"
    RUNNING = "running"
    SUCCEEDED = "succeeded"
    SKIPPED = "skipped"
    FAILED = "failed"
    PARTIAL = "partial"
    CANCELLED = "cancelled"
    TIMED_OUT = "timed_out"
    EMPTY = "empty"


class InspectionStatus(StrEnum):
    """Terminal statuses for URL metadata inspection."""

    SUCCEEDED = "succeeded"
    FAILED = "failed"


class ArchiveDisposition(StrEnum):
    """Decision produced by archive preflight."""

    READY = "ready"
    SKIP = "skip"


TERMINAL_STATUSES = frozenset(
    {
        ArchiveStatus.SUCCEEDED,
        ArchiveStatus.SKIPPED,
        ArchiveStatus.FAILED,
        ArchiveStatus.PARTIAL,
        ArchiveStatus.CANCELLED,
        ArchiveStatus.TIMED_OUT,
        ArchiveStatus.EMPTY,
    }
)


@dataclass(frozen=True, slots=True)
class ArchiveRequest:
    """Describe one URL archive request.

    Attributes:
        url: Original HTTP or HTTPS source URL.
        mode: Video or audio archive mode.
        preset: Named output preset.
    """

    url: str
    mode: ArchiveMode
    preset: str
    item_id: UUID | None = None
    variant_id: UUID | None = None

    def __post_init__(self) -> None:
        """Validate request invariants without normalizing the source URL."""
        if not self.url.strip():
            raise ValueError("url must not be blank")
        parsed = urlsplit(self.url)
        if parsed.scheme not in {"http", "https"} or not parsed.netloc:
            raise ValueError("url must use an HTTP(S) scheme and include a host")
        if not self.preset.strip():
            raise ValueError("preset must not be blank")


@dataclass(frozen=True, slots=True)
class MediaMetadata:
    """Metadata resolved from one source URL."""

    title: str
    channel: str
    playlist: str | None = None
    playlist_item_count: int | None = None

    def __post_init__(self) -> None:
        """Validate metadata required for a user-facing preview."""
        if not self.title.strip():
            raise ValueError("title must not be blank")
        if not self.channel.strip():
            raise ValueError("channel must not be blank")
        if self.playlist_item_count is not None and self.playlist_item_count < 0:
            raise ValueError("playlist_item_count must not be negative")


@dataclass(frozen=True, slots=True)
class InspectionResult:
    """Represent the result of inspecting one source URL."""

    url: str
    status: InspectionStatus
    metadata: MediaMetadata | None = None
    error_code: str | None = None
    message: str | None = None

    def __post_init__(self) -> None:
        """Ensure success and failure contain the appropriate payload."""
        if not self.url.strip():
            raise ValueError("url must not be blank")
        if self.status is InspectionStatus.SUCCEEDED and self.metadata is None:
            raise ValueError("successful inspection requires metadata")
        if self.status is InspectionStatus.FAILED and self.metadata is not None:
            raise ValueError("failed inspection must not contain metadata")


@dataclass(frozen=True, slots=True)
class ArchiveVariant:
    """Describe one selected output variant of an archive item."""

    mode: ArchiveMode
    preset: str
    variant_id: UUID = field(default_factory=uuid4)

    def __post_init__(self) -> None:
        """Validate the variant's stable output identity."""
        if not self.preset.strip():
            raise ValueError("preset must not be blank")


@dataclass(frozen=True, slots=True)
class ArchiveItemPlan:
    """Describe one source item and its selected output variants."""

    url: str
    variants: tuple[ArchiveVariant, ...]
    item_id: UUID = field(default_factory=uuid4)

    def __post_init__(self) -> None:
        """Validate URL identity and prevent ambiguous variant selection."""
        ArchiveRequest(url=self.url, mode=ArchiveMode.VIDEO, preset="video_720p")
        if not self.variants:
            raise ValueError("item plan requires at least one variant")
        keys = [(variant.mode, variant.preset) for variant in self.variants]
        if len(keys) != len(set(keys)):
            raise ValueError("item plan variants must be unique")
        variant_ids = [variant.variant_id for variant in self.variants]
        if len(variant_ids) != len(set(variant_ids)):
            raise ValueError("item plan variants must have unique identity")

    def to_requests(self) -> tuple[ArchiveRequest, ...]:
        """Expand selected variants into child archive requests."""
        return tuple(
            ArchiveRequest(
                url=self.url,
                mode=variant.mode,
                preset=variant.preset,
                item_id=self.item_id,
                variant_id=variant.variant_id,
            )
            for variant in self.variants
        )


@dataclass(frozen=True, slots=True)
class PreflightDecision:
    """Describe whether one selected variant may be archived."""

    variant_id: UUID
    disposition: ArchiveDisposition
    message: str | None = None


@dataclass(frozen=True, slots=True)
class ArchiveItemResult:
    """Represent the terminal result of one archive item attempt.

    Attributes:
        url: Original source URL.
        mode: Archive mode used for the attempt.
        preset: Preset used for the attempt.
        status: Terminal item status.
        exit_code: Downloader process exit code, if one exists.
        error_code: Normalized error code, if the attempt failed.
        message: Concise, non-sensitive message for presentation.
        output_paths: Files produced by the attempt.
        started_at: Attempt start time in UTC.
        finished_at: Attempt terminal time in UTC.
        item_id: Stable identifier for this item result.
        attempt_id: Unique identifier for this attempt.
        playlist_item_count: Number of playlist entries represented by this result.
    """

    url: str
    mode: ArchiveMode
    preset: str
    status: ArchiveStatus
    started_at: datetime
    finished_at: datetime
    exit_code: int | None = None
    error_code: str | None = None
    message: str | None = None
    output_paths: tuple[Path, ...] = ()
    item_id: UUID = field(default_factory=uuid4)
    variant_id: UUID | None = None
    attempt_id: UUID = field(default_factory=uuid4)
    playlist_item_count: int | None = None

    def __post_init__(self) -> None:
        """Validate terminal result invariants."""
        if self.status not in TERMINAL_STATUSES - {ArchiveStatus.EMPTY}:
            raise ValueError("item result must use a terminal item status")
        if not self.url.strip():
            raise ValueError("url must not be blank")
        if self.finished_at < self.started_at:
            raise ValueError("finished_at must not be earlier than started_at")
        if self.playlist_item_count is not None and self.playlist_item_count < 0:
            raise ValueError("playlist_item_count must not be negative")


@dataclass(frozen=True, slots=True)
class ArchiveParentResult:
    """Aggregate terminal child results for one planned archive item."""

    item_id: UUID
    items: tuple[ArchiveItemResult, ...]

    @property
    def status(self) -> ArchiveStatus:
        """Return the product status for this parent item."""
        if not self.items:
            return ArchiveStatus.EMPTY
        statuses = {item.status for item in self.items}
        if statuses == {ArchiveStatus.SKIPPED}:
            return ArchiveStatus.SKIPPED
        if statuses <= {ArchiveStatus.SUCCEEDED, ArchiveStatus.SKIPPED}:
            return ArchiveStatus.SUCCEEDED
        if len(statuses) == 1:
            return next(iter(statuses))
        return ArchiveStatus.PARTIAL


@dataclass(frozen=True, slots=True)
class ArchiveJobResult:
    """Aggregate item results into a job-level outcome.

    Attributes:
        job_id: Identifier for the archive job.
        items: Terminal item results in processing order.
    """

    job_id: UUID
    items: tuple[ArchiveItemResult, ...] = ()

    @property
    def status(self) -> ArchiveStatus:
        """Return the aggregate status for all item results."""
        if not self.items:
            return ArchiveStatus.EMPTY
        statuses = {item.status for item in self.items}
        if len(statuses) == 1:
            return next(iter(statuses))
        if statuses <= {ArchiveStatus.SUCCEEDED, ArchiveStatus.SKIPPED}:
            return ArchiveStatus.SUCCEEDED
        return ArchiveStatus.PARTIAL

    @property
    def has_failure(self) -> bool:
        """Return whether any item requires attention or retry."""
        return any(
            item.status
            in {ArchiveStatus.FAILED, ArchiveStatus.PARTIAL, ArchiveStatus.CANCELLED, ArchiveStatus.TIMED_OUT}
            for item in self.items
        )

    @property
    def counts_by_status(self) -> Mapping[ArchiveStatus, int]:
        """Return the number of item results for each observed status."""
        counts: dict[ArchiveStatus, int] = {}
        for item in self.items:
            counts[item.status] = counts.get(item.status, 0) + 1
        return counts

    @property
    def parent_results(self) -> tuple[ArchiveParentResult, ...]:
        """Return child results grouped by parent item identity."""
        grouped: dict[UUID, list[ArchiveItemResult]] = {}
        for item in self.items:
            grouped.setdefault(item.item_id, []).append(item)
        return tuple(ArchiveParentResult(item_id=item_id, items=tuple(items)) for item_id, items in grouped.items())

    @property
    def exit_code(self) -> int:
        """Return the CLI exit code for this job."""
        return 1 if self.has_failure else 0

    @classmethod
    def from_items(cls, items: list[ArchiveItemResult], job_id: UUID | None = None) -> ArchiveJobResult:
        """Create a job result from ordered item results.

        Args:
            items: Terminal item results in processing order.
            job_id: Optional existing job identifier.

        Returns:
            An aggregate archive job result.
        """
        return cls(job_id=job_id or uuid4(), items=tuple(items))


def utc_now() -> datetime:
    """Return the current timezone-aware UTC timestamp."""
    return datetime.now(UTC)
