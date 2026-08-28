# Path: packages/yt_archive_core/src/yt_archive_core/application.py
# Brief: Orchestrate sequential archive requests and persist terminal results.

"""Application service for the first archive execution flow."""

from __future__ import annotations

from datetime import datetime
from typing import cast
from uuid import UUID, uuid4

from yt_archive_core.config import ArchiveConfig
from yt_archive_core.domain import (
    ArchiveDisposition,
    ArchiveItemPlan,
    ArchiveItemResult,
    ArchiveJobResult,
    ArchiveMode,
    ArchiveRequest,
    ArchiveStatus,
    InspectionResult,
    InspectionStatus,
    PreflightDecision,
    utc_now,
)
from yt_archive_core.history import HistoryRecord, HistoryStore, TerminalStatus
from yt_archive_core.infrastructure.diagnostics import classify_failure
from yt_archive_core.ports import (
    ArchivePresencePort,
    DownloaderPort,
    MetadataInspectionError,
    MetadataInspectorPort,
    ProcessCancelledError,
    ProcessItemResult,
    ProcessResult,
    ProcessTimeoutError,
)


class ArchiveHistoryError(RuntimeError):
    """Report history persistence failure without losing completed results."""

    def __init__(self, message: str, partial_result: ArchiveJobResult) -> None:
        """Initialize the error with the completed portion of a job."""
        super().__init__(message)
        self.partial_result = partial_result


class InspectUrl:
    """Validate and inspect one URL for a user-facing archive preview."""

    def __init__(self, inspector: MetadataInspectorPort) -> None:
        """Initialize the use case with a metadata adapter."""
        self._inspector = inspector

    def run(self, url: str, timeout_seconds: float | None = None) -> InspectionResult:
        """Return a structured inspection outcome without persisting history.

        Args:
            url: HTTP(S) source URL.
            timeout_seconds: Optional inspection timeout.

        Returns:
            A successful metadata result or an actionable failure result.
        """
        try:
            request = ArchiveRequest(url=url, mode=ArchiveMode.VIDEO, preset="video_720p")
        except ValueError as error:
            return InspectionResult(
                url=url,
                status=InspectionStatus.FAILED,
                error_code="invalid_request",
                message=str(error),
            )
        try:
            metadata = self._inspector.inspect(request.url, timeout_seconds)
        except MetadataInspectionError as error:
            return InspectionResult(
                url=request.url,
                status=InspectionStatus.FAILED,
                error_code=error.error_code,
                message=error.message,
            )
        except (FileNotFoundError, TimeoutError) as error:
            return InspectionResult(
                url=request.url,
                status=InspectionStatus.FAILED,
                error_code="inspection_unavailable",
                message=str(error),
            )
        return InspectionResult(url=request.url, status=InspectionStatus.SUCCEEDED, metadata=metadata)


class PreflightArchive:
    """Resolve skip or replace decisions before archive execution."""

    def __init__(self, presence: ArchivePresencePort) -> None:
        """Initialize the preflight use case with an archive presence adapter."""
        self._presence = presence

    def run(self, plan: ArchiveItemPlan, replace: bool = False) -> tuple[PreflightDecision, ...]:
        """Return one decision for every selected variant.

        Args:
            plan: Validated source item and selected output variants.
            replace: Explicitly allow replacing already archived variants.

        Returns:
            Decisions in the same order as the plan's variants.
        """
        decisions: list[PreflightDecision] = []
        for variant in plan.variants:
            if not self._presence.is_archived(plan.url, variant):
                decisions.append(PreflightDecision(variant.variant_id, ArchiveDisposition.READY))
            elif replace:
                decisions.append(PreflightDecision(variant.variant_id, ArchiveDisposition.READY, "replace confirmed"))
            else:
                decisions.append(PreflightDecision(variant.variant_id, ArchiveDisposition.SKIP, "already archived"))
        return tuple(decisions)


class PreviewArchive:
    """Build a non-executing archive result for preview adapters."""

    def run(self, requests: list[ArchiveRequest]) -> ArchiveJobResult:
        """Return skipped preview results without invoking tools or history.

        Args:
            requests: Ordered, validated archive requests.

        Returns:
            A job result whose items describe the requests that would execute.
        """
        now = utc_now()
        items = tuple(
            ArchiveItemResult(
                url=request.url,
                mode=request.mode,
                preset=request.preset,
                status=ArchiveStatus.SKIPPED,
                message="preview; no download started",
                item_id=request.item_id or uuid4(),
                variant_id=request.variant_id,
                started_at=now,
                finished_at=now,
            )
            for request in requests
        )
        return ArchiveJobResult.from_items(list(items))


class ArchiveService:
    """Run archive requests sequentially and persist their terminal outcomes."""

    def __init__(self, downloader: DownloaderPort, history_store: HistoryStore) -> None:
        """Initialize the archive application service.

        Args:
            downloader: Adapter that executes one archive request.
            history_store: Store for terminal item attempts.
        """
        self._downloader = downloader
        self._history_store = history_store

    def run_plans(
        self, plans: list[ArchiveItemPlan], config: ArchiveConfig, job_id: UUID | None = None
    ) -> ArchiveJobResult:
        """Expand parent plans into child requests and execute them in order.

        Args:
            plans: Validated source items and selected output variants.
            config: Validated runtime configuration.
            job_id: Optional identifier for the archive job.

        Returns:
            Aggregated child results with parent and variant identities preserved.
        """
        requests = [request for plan in plans for request in plan.to_requests()]
        return self.run(requests, config, job_id=job_id)

    def run(
        self, requests: list[ArchiveRequest], config: ArchiveConfig, job_id: UUID | None = None
    ) -> ArchiveJobResult:
        """Run requests in order and persist each terminal item result.

        Args:
            requests: Ordered archive requests.
            config: Validated runtime configuration.
            job_id: Optional identifier for an existing job.

        Returns:
            Aggregated job result in request order.
        """
        resolved_job_id = job_id or uuid4()
        if config.dry_run:
            return ArchiveJobResult(
                job_id=resolved_job_id,
                items=tuple(self._dry_run_result(request) for request in requests),
            )
        results: list[ArchiveItemResult] = []
        for request in requests:
            item_results = self._run_one(request, config)
            results.extend(item_results)
            try:
                records = [self._to_history_record(result, resolved_job_id) for result in item_results]
                append_many = getattr(self._history_store, "append_many", None)
                if append_many is not None:
                    append_many(records)
                else:
                    for record in records:
                        self._history_store.append(record)
            except (OSError, ValueError) as error:
                partial_result = ArchiveJobResult(job_id=resolved_job_id, items=tuple(results))
                raise ArchiveHistoryError(str(error), partial_result) from error
        return ArchiveJobResult(job_id=resolved_job_id, items=tuple(results))

    @staticmethod
    def _dry_run_result(request: ArchiveRequest) -> ArchiveItemResult:
        """Create a preview result without invoking external tools."""
        now = utc_now()
        return ArchiveItemResult(
            url=request.url,
            mode=request.mode,
            preset=request.preset,
            status=ArchiveStatus.SKIPPED,
            message="dry-run",
            item_id=request.item_id or uuid4(),
            variant_id=request.variant_id,
            started_at=now,
            finished_at=now,
        )

    def _run_one(self, request: ArchiveRequest, config: ArchiveConfig) -> list[ArchiveItemResult]:
        """Execute one request and normalize expected adapter failures."""
        started_at = utc_now()
        try:
            process_result = self._downloader.download(request, config)
            return self._results_from_process(request, process_result, started_at)
        except ProcessTimeoutError as error:
            return [
                ArchiveItemResult(
                    url=request.url,
                    mode=request.mode,
                    preset=request.preset,
                    status=ArchiveStatus.TIMED_OUT,
                    item_id=request.item_id or uuid4(),
                    variant_id=request.variant_id,
                    error_code="timeout",
                    message=str(error),
                    started_at=started_at,
                    finished_at=utc_now(),
                )
            ]
        except ProcessCancelledError as error:
            return [
                ArchiveItemResult(
                    url=request.url,
                    mode=request.mode,
                    preset=request.preset,
                    status=ArchiveStatus.CANCELLED,
                    item_id=request.item_id or uuid4(),
                    variant_id=request.variant_id,
                    error_code="cancelled",
                    message=str(error),
                    started_at=started_at,
                    finished_at=utc_now(),
                )
            ]
        except FileNotFoundError as error:
            return [
                ArchiveItemResult(
                    url=request.url,
                    mode=request.mode,
                    preset=request.preset,
                    status=ArchiveStatus.FAILED,
                    item_id=request.item_id or uuid4(),
                    variant_id=request.variant_id,
                    error_code="downloader_not_found",
                    message=str(error),
                    started_at=started_at,
                    finished_at=utc_now(),
                )
            ]

    @staticmethod
    def _results_from_process(
        request: ArchiveRequest,
        process_result: ProcessResult,
        started_at: datetime,
    ) -> list[ArchiveItemResult]:
        """Convert process observations into terminal item results."""
        observations = list(
            process_result.item_results
            or (
                ProcessItemResult(
                    url=request.url,
                    returncode=process_result.returncode,
                    stdout=process_result.stdout,
                    stderr=process_result.stderr,
                    output_paths=process_result.output_paths,
                    archive_skipped=process_result.archive_skipped,
                ),
            )
        )
        if (
            process_result.item_results
            and process_result.returncode != 0
            and all(observation.returncode == 0 for observation in observations)
        ):
            observations.append(
                ProcessItemResult(
                    url=request.url,
                    returncode=process_result.returncode,
                    stdout=process_result.stdout,
                    stderr=process_result.stderr,
                    partial_failure=True,
                )
            )
        declared_count = max(
            (observation.playlist_item_count or 0 for observation in observations),
            default=0,
        )
        observed_indexes = {
            observation.playlist_index for observation in observations if observation.playlist_index is not None
        }
        skipped_count = sum(1 for observation in observations if observation.archive_skipped)
        if (
            process_result.returncode == 0
            and declared_count
            and len(observed_indexes) + skipped_count < declared_count
            and observed_indexes
        ):
            observations.append(
                ProcessItemResult(
                    url=request.url,
                    returncode=1,
                    stderr="One or more playlist items produced no completion event.",
                    partial_failure=True,
                    playlist_item_count=declared_count,
                )
            )
        real_observation_count = sum(1 for observation in observations if not observation.partial_failure)
        playlist_item_count = declared_count or real_observation_count if process_result.item_results else None
        return [
            ArchiveService._result_from_observation(request, observation, started_at, playlist_item_count)
            for observation in observations
        ]

    @staticmethod
    def _result_from_observation(
        request: ArchiveRequest,
        observation: ProcessItemResult,
        started_at: datetime,
        playlist_item_count: int | None,
    ) -> ArchiveItemResult:
        """Convert one process observation into a terminal item result."""
        succeeded = observation.returncode == 0
        skipped = succeeded and observation.archive_skipped
        diagnostic = (
            None if succeeded else classify_failure(observation.stderr, observation.stdout, observation.returncode)
        )
        output_missing = succeeded and not skipped and not observation.output_paths
        status = (
            ArchiveStatus.FAILED
            if output_missing
            else ArchiveStatus.SKIPPED
            if skipped
            else ArchiveStatus.SUCCEEDED
            if succeeded
            else ArchiveStatus.FAILED
        )
        return ArchiveItemResult(
            url=observation.url,
            mode=request.mode,
            preset=request.preset,
            status=status,
            exit_code=observation.returncode,
            error_code=(
                "output_validation_failed"
                if output_missing
                else "partial_playlist_failure"
                if observation.partial_failure
                else None
                if diagnostic is None
                else diagnostic.error_code
            ),
            message=(
                "Downloader reported success but produced no output file."
                if output_missing
                else None
                if diagnostic is None
                else diagnostic.message
            ),
            output_paths=observation.output_paths,
            item_id=request.item_id or uuid4(),
            variant_id=request.variant_id,
            playlist_item_count=playlist_item_count,
            started_at=started_at,
            finished_at=utc_now(),
        )

    @staticmethod
    def _to_history_record(result: ArchiveItemResult, job_id: UUID) -> HistoryRecord:
        """Map a domain result into the persisted history schema."""
        return HistoryRecord(
            job_id=job_id,
            item_id=result.item_id,
            variant_id=result.variant_id,
            attempt_id=result.attempt_id,
            url=result.url,
            mode=result.mode.value,
            preset=result.preset,
            status=cast(TerminalStatus, result.status.value),
            error_code=result.error_code,
            exit_code=result.exit_code,
            message=result.message,
            output_paths=[str(path) for path in result.output_paths],
            started_at=result.started_at,
            finished_at=result.finished_at,
        )
