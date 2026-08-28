# Path: tests/test_application.py
# Brief: Verify sequential archive execution and history integration.

from collections.abc import Iterable
from pathlib import Path

import pytest
from yt_archive_core.application import (
    ArchiveHistoryError,
    ArchiveService,
    InspectUrl,
    PreflightArchive,
    PreviewArchive,
)
from yt_archive_core.config import ArchiveConfig
from yt_archive_core.domain import (
    ArchiveDisposition,
    ArchiveItemPlan,
    ArchiveMode,
    ArchiveRequest,
    ArchiveStatus,
    ArchiveVariant,
    InspectionStatus,
    MediaMetadata,
)
from yt_archive_core.history import HistoryStore
from yt_archive_core.ports import (
    MetadataInspectionError,
    ProcessCancelledError,
    ProcessItemResult,
    ProcessResult,
    ProcessTimeoutError,
)


class FakeInspector:
    """Return configured metadata or raise a deterministic adapter error."""

    def __init__(self, outcome: MediaMetadata | Exception) -> None:
        """Store the inspection outcome."""
        self.outcome = outcome
        self.calls: list[tuple[str, float | None]] = []

    def inspect(self, url: str, timeout_seconds: float | None = None) -> MediaMetadata:
        """Record the request and return or raise its configured outcome."""
        self.calls.append((url, timeout_seconds))
        if isinstance(self.outcome, Exception):
            raise self.outcome
        return self.outcome


class FakePresence:
    """Report archived state for selected variants without filesystem access."""

    def __init__(self, archived: set[str]) -> None:
        """Store archived variant presets."""
        self.archived = archived

    def is_archived(self, url: str, variant: ArchiveVariant) -> bool:
        """Return configured presence for a variant preset."""
        return variant.preset in self.archived


class FakeDownloader:
    """Return configured results without starting yt-dlp."""

    def __init__(self, outcomes: Iterable[ProcessResult | Exception]) -> None:
        """Store one outcome per download call."""
        self._outcomes = iter(outcomes)
        self.calls: list[str] = []

    def download(self, request: ArchiveRequest, config: ArchiveConfig) -> ProcessResult:
        """Record the URL and return or raise the next configured outcome."""
        self.calls.append(request.url)
        outcome = next(self._outcomes)
        if isinstance(outcome, Exception):
            raise outcome
        return outcome


def make_request(url: str = "https://example.com/video") -> ArchiveRequest:
    """Build a valid video request."""
    return ArchiveRequest(url, ArchiveMode.VIDEO, "video_720p")


def make_config(tmp_path: Path, dry_run: bool = False) -> ArchiveConfig:
    """Build a valid archive configuration."""
    return ArchiveConfig(
        preset="video_720p",
        output_root=tmp_path / "output",
        archive_file=tmp_path / "archive.txt",
        dry_run=dry_run,
    )


def test_service_runs_sequentially_and_persists_each_result(tmp_path: Path):
    """Each process result becomes an item result and history record."""
    output_path = tmp_path / "video.mp4"
    output_path.write_bytes(b"video")
    downloader = FakeDownloader([ProcessResult(0, "", "", (output_path,)), ProcessResult(1, "", "failed")])
    store = HistoryStore(tmp_path / "history.jsonl", tmp_path / "history.md")
    service = ArchiveService(downloader, store)

    result = service.run([make_request(), make_request("https://example.com/other")], make_config(tmp_path))

    assert [item.status for item in result.items] == [ArchiveStatus.SUCCEEDED, ArchiveStatus.FAILED]
    assert result.status is ArchiveStatus.PARTIAL
    assert result.exit_code == 1
    assert downloader.calls == ["https://example.com/video", "https://example.com/other"]
    assert len(store.read()) == 2
    assert store.read()[1].error_code == "process_failed"


def test_inspect_url_returns_metadata_from_port():
    """Inspect use case maps adapter metadata into a successful result."""
    inspector = FakeInspector(MediaMetadata(title="Example", channel="Channel"))

    result = InspectUrl(inspector).run("https://example.com/video", timeout_seconds=10)

    assert result.status is InspectionStatus.SUCCEEDED
    assert result.metadata is not None
    assert result.metadata.title == "Example"
    assert inspector.calls == [("https://example.com/video", 10)]


def test_inspect_url_returns_actionable_failure_without_calling_port_for_invalid_url():
    """Invalid input fails before an external inspector is invoked."""
    inspector = FakeInspector(MediaMetadata(title="Unused", channel="Unused"))

    result = InspectUrl(inspector).run("not-a-url")

    assert result.status is InspectionStatus.FAILED
    assert result.error_code == "invalid_request"
    assert inspector.calls == []


def test_inspect_url_preserves_adapter_error_code():
    """Adapter failures remain machine-readable and do not create metadata."""
    inspector = FakeInspector(MetadataInspectionError("authentication_required", "Sign-in required"))

    result = InspectUrl(inspector).run("https://example.com/video")

    assert result.status is InspectionStatus.FAILED
    assert result.error_code == "authentication_required"
    assert result.metadata is None


def test_preflight_marks_archived_variants_for_replacement():
    """Preflight keeps new variants ready and blocks archived ones by default."""
    plan = ArchiveItemPlan(
        url="https://example.com/video",
        variants=(
            ArchiveVariant(ArchiveMode.VIDEO, "video_720p"),
            ArchiveVariant(ArchiveMode.AUDIO, "audio_mp3"),
        ),
    )

    decisions = PreflightArchive(FakePresence({"video_720p"})).run(plan)

    assert [decision.disposition for decision in decisions] == [
        ArchiveDisposition.SKIP,
        ArchiveDisposition.READY,
    ]


def test_preflight_allows_archived_variant_only_with_explicit_replace():
    """Replace policy is opt-in and produces a ready decision."""
    variant = ArchiveVariant(ArchiveMode.VIDEO, "video_720p")
    plan = ArchiveItemPlan(url="https://example.com/video", variants=(variant,))

    decision = PreflightArchive(FakePresence({"video_720p"})).run(plan, replace=True)[0]

    assert decision.disposition is ArchiveDisposition.READY
    assert decision.message == "replace confirmed"


def test_preview_archive_does_not_call_downloader_or_write_history():
    """Preview returns explicit no-download results for validated requests."""
    result = PreviewArchive().run([make_request()])

    assert result.status is ArchiveStatus.SKIPPED
    assert result.items[0].message == "preview; no download started"


def test_service_maps_timeout_to_terminal_result_and_history(tmp_path: Path):
    """Timeouts are not reported as successful downloads."""
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(FakeDownloader([ProcessTimeoutError("timed out")]), store)

    result = service.run([make_request()], make_config(tmp_path))

    assert result.items[0].status is ArchiveStatus.TIMED_OUT
    assert result.items[0].error_code == "timeout"
    assert store.read()[0].status == "timed_out"


def test_service_maps_cancellation_to_terminal_result_and_history(tmp_path: Path):
    """Cancellation is persisted distinctly from timeout and failure."""
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(FakeDownloader([ProcessCancelledError("cancelled")]), store)

    result = service.run([make_request()], make_config(tmp_path))

    assert result.items[0].status is ArchiveStatus.CANCELLED
    assert result.items[0].error_code == "cancelled"
    assert store.read()[0].status == "cancelled"


def test_service_classifies_authentication_failure(tmp_path: Path):
    """Common yt-dlp bot checks receive a stable error code."""
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(FakeDownloader([ProcessResult(1, "", "Sign in to confirm you are not a bot")]), store)

    result = service.run([make_request()], make_config(tmp_path))

    assert result.items[0].error_code == "authentication_required"


def test_service_rejects_success_without_output(tmp_path: Path):
    """A zero exit code without an output file is not a successful archive."""
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(FakeDownloader([ProcessResult(0, "", "")]), store)

    result = service.run([make_request()], make_config(tmp_path))

    assert result.items[0].status is ArchiveStatus.FAILED
    assert result.items[0].error_code == "output_validation_failed"
    assert store.read()[0].error_code == "output_validation_failed"


def test_service_aggregates_playlist_item_observations(tmp_path: Path):
    """Item observations produce per-entry history and a partial job."""
    first_output = tmp_path / "first.mp4"
    first_output.write_bytes(b"first")
    second_url = "https://example.com/second"
    observations = (
        ProcessItemResult("https://example.com/first", 0, output_paths=(first_output,), playlist_item_count=5),
        ProcessItemResult(second_url, 1, stderr="format unavailable", playlist_item_count=5),
    )
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(FakeDownloader([ProcessResult(1, "", "", item_results=observations)]), store)

    result = service.run([make_request("https://example.com/playlist")], make_config(tmp_path))

    assert [item.url for item in result.items] == ["https://example.com/first", second_url]
    assert [item.status for item in result.items] == [ArchiveStatus.SUCCEEDED, ArchiveStatus.FAILED]
    assert all(item.playlist_item_count == 5 for item in result.items)
    assert result.status is ArchiveStatus.PARTIAL
    assert result.counts_by_status == {ArchiveStatus.SUCCEEDED: 1, ArchiveStatus.FAILED: 1}
    assert [record.url for record in store.read()] == ["https://example.com/first", second_url]


def test_service_preserves_unattributed_playlist_process_failure(tmp_path: Path):
    """A failed process adds an explicit fallback failure after successes."""
    output_path = tmp_path / "first.mp4"
    output_path.write_bytes(b"first")
    observations = (ProcessItemResult("https://example.com/first", 0, output_paths=(output_path,)),)
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(FakeDownloader([ProcessResult(1, "", "process failed", item_results=observations)]), store)

    result = service.run([make_request("https://example.com/playlist")], make_config(tmp_path))

    assert len(result.items) == 2
    assert result.items[1].url == "https://example.com/playlist"
    assert result.items[1].error_code == "partial_playlist_failure"
    assert all(item.playlist_item_count == 1 for item in result.items)
    assert result.status is ArchiveStatus.PARTIAL


def test_service_detects_missing_playlist_completion_event(tmp_path: Path):
    """Missing indexed events become an explicit partial failure."""
    output_path = tmp_path / "first.mp4"
    output_path.write_bytes(b"first")
    observations = (
        ProcessItemResult(
            "https://example.com/first", 0, output_paths=(output_path,), playlist_index=1, playlist_item_count=3
        ),
        ProcessItemResult(
            "https://example.com/third",
            0,
            output_paths=(tmp_path / "third.mp4",),
            playlist_index=3,
            playlist_item_count=3,
        ),
    )
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(FakeDownloader([ProcessResult(0, "", "", item_results=observations)]), store)

    result = service.run([make_request("https://example.com/playlist")], make_config(tmp_path))

    assert len(result.items) == 3
    assert result.items[-1].error_code == "partial_playlist_failure"
    assert result.status is ArchiveStatus.PARTIAL


def test_service_counts_archive_skips_in_playlist_completion(tmp_path: Path):
    """Already archived playlist entries do not create a false partial failure."""
    output_path = tmp_path / "new.mp4"
    output_path.write_bytes(b"new")
    observations = (
        ProcessItemResult(
            "https://www.youtube.com/watch?v=old1", 0, archive_skipped=True, event="skipped", playlist_item_count=3
        ),
        ProcessItemResult(
            "https://example.com/new", 0, output_paths=(output_path,), playlist_index=3, playlist_item_count=3
        ),
        ProcessItemResult(
            "https://www.youtube.com/watch?v=old2", 0, archive_skipped=True, event="skipped", playlist_item_count=3
        ),
    )
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(FakeDownloader([ProcessResult(0, "", "", item_results=observations)]), store)

    result = service.run([make_request("https://example.com/playlist")], make_config(tmp_path))

    assert [item.status for item in result.items] == [
        ArchiveStatus.SKIPPED,
        ArchiveStatus.SUCCEEDED,
        ArchiveStatus.SKIPPED,
    ]
    assert result.status is ArchiveStatus.SUCCEEDED
    assert result.exit_code == 0


def test_service_preserves_archive_skip(tmp_path: Path):
    """A successful archive skip remains distinct from a new download."""
    store = HistoryStore(tmp_path / "history.jsonl")
    downloader = FakeDownloader(
        [ProcessResult(0, "has already been recorded in the archive", "", archive_skipped=True)]
    )
    service = ArchiveService(downloader, store)

    result = service.run([make_request()], make_config(tmp_path))

    assert result.items[0].status is ArchiveStatus.SKIPPED
    assert store.read()[0].status == "skipped"


def test_service_runs_plan_variants_and_preserves_child_identity(tmp_path: Path):
    """A multi-variant plan creates one executable result per selected child."""
    video_output = tmp_path / "video.mp4"
    audio_output = tmp_path / "audio.mp3"
    video_output.write_bytes(b"video")
    audio_output.write_bytes(b"audio")
    plan = ArchiveItemPlan(
        url="https://example.com/video",
        variants=(
            ArchiveVariant(ArchiveMode.VIDEO, "video_720p"),
            ArchiveVariant(ArchiveMode.AUDIO, "audio_mp3"),
        ),
    )
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(
        FakeDownloader(
            [
                ProcessResult(0, "", "", output_paths=(video_output,)),
                ProcessResult(0, "", "", output_paths=(audio_output,)),
            ]
        ),
        store,
    )

    result = service.run_plans([plan], make_config(tmp_path))

    assert [item.mode for item in result.items] == [ArchiveMode.VIDEO, ArchiveMode.AUDIO]
    assert [item.item_id for item in result.items] == [plan.item_id, plan.item_id]
    assert [item.variant_id for item in result.items] == [variant.variant_id for variant in plan.variants]
    assert [record.item_id for record in store.read()] == [plan.item_id, plan.item_id]
    assert [record.variant_id for record in store.read()] == [variant.variant_id for variant in plan.variants]


def test_service_plan_preserves_child_identity_for_dry_run(tmp_path: Path):
    """Dry-run child results retain parent and variant identity without history."""
    plan = ArchiveItemPlan(
        url="https://example.com/video",
        variants=(ArchiveVariant(ArchiveMode.VIDEO, "video_720p"),),
    )
    store = HistoryStore(tmp_path / "history.jsonl")

    result = ArchiveService(FakeDownloader([]), store).run_plans([plan], make_config(tmp_path, dry_run=True))

    assert result.items[0].item_id == plan.item_id
    assert result.items[0].variant_id == plan.variants[0].variant_id


def test_service_dry_run_does_not_persist_history(tmp_path: Path):
    """Dry-run does not invoke the downloader or create history."""
    downloader = FakeDownloader([])
    store = HistoryStore(tmp_path / "history.jsonl")
    service = ArchiveService(downloader, store)

    result = service.run([make_request()], make_config(tmp_path, dry_run=True))

    assert result.items[0].status is ArchiveStatus.SKIPPED
    assert result.items[0].message == "dry-run"
    assert downloader.calls == []
    assert store.read() == []


def test_service_preserves_partial_result_when_history_write_fails(tmp_path: Path):
    """History failure exposes completed results for operational reporting."""
    output_path = tmp_path / "result.mp4"
    output_path.write_bytes(b"result")

    class BrokenHistoryStore:
        """Fail history persistence deterministically."""

        def append(self, record):
            """Raise a simulated storage error."""
            raise OSError("history unavailable")

    service = ArchiveService(
        FakeDownloader([ProcessResult(0, "", "", output_paths=(output_path,))]),
        BrokenHistoryStore(),
    )

    with pytest.raises(ArchiveHistoryError) as caught:
        service.run([make_request()], make_config(tmp_path))

    assert len(caught.value.partial_result.items) == 1
    assert caught.value.partial_result.items[0].status is ArchiveStatus.SUCCEEDED
