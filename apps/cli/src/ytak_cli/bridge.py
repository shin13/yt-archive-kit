# Path: apps/cli/src/ytak_cli/bridge.py
# Brief: Serve the versioned local JSON bridge over standard streams.

"""Line-oriented local bridge transport for native adapters."""

from __future__ import annotations

import os
import sys
from pathlib import Path
from typing import TextIO, cast
from uuid import UUID, uuid4

from yt_archive_core.application import ArchiveService, InspectUrl, PreflightArchive, PreviewArchive
from yt_archive_core.config import ArchiveConfig, PresetName
from yt_archive_core.domain import (
    ArchiveItemPlan,
    ArchiveItemResult,
    ArchiveJobResult,
    ArchiveMode,
    ArchiveRequest,
    ArchiveVariant,
    InspectionResult,
    MediaMetadata,
)
from yt_archive_core.history import HistoryStore
from yt_archive_core.infrastructure.downloader import YtDlpDownloader
from yt_archive_core.infrastructure.metadata import YtDlpMetadataInspector
from yt_archive_core.infrastructure.presence import HistoryArchivePresence
from yt_archive_core.ports import MetadataInspectionError, ProcessResult
from yt_archive_core.protocol import BridgeError, BridgeResponse, decode_request, encode_response

_NULL_REQUEST_ID = UUID(int=0)


class FixtureInspector:
    """Resolve explicitly supplied fixture metadata for bridge acceptance tests."""

    def __init__(self, metadata: MediaMetadata | None) -> None:
        """Store optional fixture metadata."""
        self._metadata = metadata

    def inspect(self, url: str, timeout_seconds: float | None = None) -> MediaMetadata:
        """Return fixture metadata or report that a real inspector is unavailable."""
        if self._metadata is None:
            raise MetadataInspectionError("inspection_unavailable", "No metadata inspector is configured")
        return self._metadata


def _fixture_metadata(payload: dict[str, object]) -> MediaMetadata | None:
    """Build metadata only from an explicit bridge fixture payload."""
    raw_metadata = payload.get("fixture_metadata")
    if raw_metadata is None:
        return None
    if not isinstance(raw_metadata, dict):
        raise TypeError("fixture_metadata must be an object")
    return MediaMetadata(
        title=str(raw_metadata.get("title", "")),
        channel=str(raw_metadata.get("channel", "")),
        playlist=(str(raw_metadata["playlist"]) if raw_metadata.get("playlist") is not None else None),
        playlist_item_count=(
            int(raw_metadata["playlist_item_count"]) if raw_metadata.get("playlist_item_count") is not None else None
        ),
    )


def _inspection_payload(result: InspectionResult) -> dict[str, object]:
    """Serialize an inspection result without exposing adapter internals."""
    metadata = None
    if result.metadata is not None:
        metadata = {
            "title": result.metadata.title,
            "channel": result.metadata.channel,
            "playlist": result.metadata.playlist,
            "playlist_item_count": result.metadata.playlist_item_count,
        }
    return {
        "url": result.url,
        "status": result.status.value,
        "metadata": metadata,
        "error_code": result.error_code,
        "message": result.message,
    }


def _preview_payload(result: ArchiveJobResult) -> dict[str, object]:
    """Serialize the core dry-run result for an adapter."""
    return {
        "job_id": str(result.job_id),
        "status": result.status.value,
        "items": [
            {
                "url": item.url,
                "mode": item.mode.value,
                "preset": item.preset,
                "status": item.status.value,
                "message": item.message,
                "item_id": str(item.item_id),
                "variant_id": str(item.variant_id) if item.variant_id is not None else None,
            }
            for item in result.items
        ],
        "parents": [
            {
                "item_id": str(parent.item_id),
                "status": parent.status.value,
                "variant_ids": [str(item.variant_id) for item in parent.items if item.variant_id is not None],
            }
            for parent in result.parent_results
        ],
    }


def _required_uuid(value: object, field_name: str) -> UUID:
    """Parse a required UUID field from an untrusted bridge payload."""
    if not isinstance(value, str):
        raise TypeError(f"{field_name} must be a UUID string")
    try:
        return UUID(value)
    except ValueError as error:
        raise ValueError(f"{field_name} must be a UUID string") from error


def _preview_requests(payload: dict[str, object]) -> list[ArchiveRequest]:
    """Decode parent plans or the legacy single-variant preview payload."""
    raw_plans = payload.get("plans")
    if raw_plans is None:
        mode = ArchiveMode(str(payload.get("mode", "")))
        preset = str(payload.get("preset", ""))
        return [ArchiveRequest(str(payload.get("url", "")), mode, preset)]
    if not isinstance(raw_plans, list):
        raise TypeError("plans must be an array")

    requests: list[ArchiveRequest] = []
    for raw_plan in raw_plans:
        if not isinstance(raw_plan, dict):
            raise TypeError("each plan must be an object")
        raw_variants = raw_plan.get("variants")
        if not isinstance(raw_variants, list):
            raise TypeError("plan variants must be an array")
        variants: list[ArchiveVariant] = []
        for raw_variant in raw_variants:
            if not isinstance(raw_variant, dict):
                raise TypeError("each variant must be an object")
            variants.append(
                ArchiveVariant(
                    mode=ArchiveMode(str(raw_variant.get("mode", ""))),
                    preset=str(raw_variant.get("preset", "")),
                    variant_id=_required_uuid(raw_variant.get("variant_id"), "variant_id"),
                )
            )
        plan = ArchiveItemPlan(
            url=str(raw_plan.get("url", "")),
            variants=tuple(variants),
            item_id=_required_uuid(raw_plan.get("item_id"), "item_id"),
        )
        requests.extend(plan.to_requests())
    return requests


def _preflight_plans(payload: dict[str, object]) -> list[ArchiveItemPlan]:
    """Decode required parent plans for a preflight request."""
    raw_plans = payload.get("plans")
    if not isinstance(raw_plans, list):
        raise TypeError("plans must be an array")
    plans: list[ArchiveItemPlan] = []
    for raw_plan in raw_plans:
        if not isinstance(raw_plan, dict):
            raise TypeError("each plan must be an object")
        raw_variants = raw_plan.get("variants")
        if not isinstance(raw_variants, list):
            raise TypeError("plan variants must be an array")
        variants = [
            ArchiveVariant(
                mode=ArchiveMode(str(raw_variant.get("mode", ""))),
                preset=str(raw_variant.get("preset", "")),
                variant_id=_required_uuid(raw_variant.get("variant_id"), "variant_id"),
            )
            for raw_variant in raw_variants
            if isinstance(raw_variant, dict)
        ]
        if len(variants) != len(raw_variants):
            raise TypeError("each variant must be an object")
        plans.append(
            ArchiveItemPlan(
                url=str(raw_plan.get("url", "")),
                variants=tuple(variants),
                item_id=_required_uuid(raw_plan.get("item_id"), "item_id"),
            )
        )
    return plans


def _history_store() -> HistoryStore:
    """Build the local canonical history store used by preflight."""
    data_root = Path(os.environ.get("YTAK_DATA_HOME", str(Path.home() / ".ytak"))).expanduser()
    return HistoryStore(data_root / "history.jsonl", data_root / "history.md")


def _preflight_payload(payload: dict[str, object]) -> dict[str, object]:
    """Resolve and serialize per-variant archive preflight decisions."""
    plans = _preflight_plans(payload)
    replace = payload.get("replace", False)
    if not isinstance(replace, bool):
        raise TypeError("replace must be a boolean")
    presence = HistoryArchivePresence(_history_store())
    return {
        "replace": replace,
        "plans": [
            {
                "item_id": str(plan.item_id),
                "decisions": [
                    {
                        "variant_id": str(decision.variant_id),
                        "disposition": decision.disposition.value,
                        "message": decision.message,
                    }
                    for decision in PreflightArchive(presence).run(plan, replace=replace)
                ],
            }
            for plan in plans
        ],
    }


class FixtureDownloader:
    """Execute explicit archive fixtures without contacting external services."""

    def __init__(self, fixture_results: dict[UUID, dict[str, object]]) -> None:
        """Store per-variant fixture outcomes."""
        self._fixture_results = fixture_results

    def download(self, request: ArchiveRequest, config: ArchiveConfig) -> ProcessResult:
        """Return one configured result and create fixture output evidence."""
        fixture = self._fixture_results.get(request.variant_id or UUID(int=0), {})
        status = str(fixture.get("status", "succeeded"))
        if status == "skipped":
            return ProcessResult(returncode=0, stdout="", stderr="", archive_skipped=True)
        if status == "failed":
            return ProcessResult(returncode=1, stdout="", stderr="fixture archive failed")
        if status != "succeeded":
            raise ValueError("fixture result status must be succeeded, skipped, or failed")
        raw_paths = fixture.get("output_paths")
        if raw_paths is None:
            paths = (config.output_root / f"{request.variant_id}.fixture",)
        elif isinstance(raw_paths, list) and all(isinstance(path, str) and path.strip() for path in raw_paths):
            paths = tuple(Path(path).expanduser() for path in raw_paths)
        else:
            raise TypeError("fixture output_paths must be an array of non-blank strings")
        for path in paths:
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_bytes(b"fixture archive output")
        return ProcessResult(returncode=0, stdout="", stderr="", output_paths=paths)


def _archive_plans(payload: dict[str, object]) -> list[ArchiveItemPlan]:
    """Decode parent plans for an archive operation."""
    raw_plans = payload.get("plans")
    if not isinstance(raw_plans, list):
        raise TypeError("plans must be an array")
    plans: list[ArchiveItemPlan] = []
    for raw_plan in raw_plans:
        if not isinstance(raw_plan, dict):
            raise TypeError("each plan must be an object")
        raw_variants = raw_plan.get("variants")
        if not isinstance(raw_variants, list):
            raise TypeError("plan variants must be an array")
        variants: list[ArchiveVariant] = []
        for raw_variant in raw_variants:
            if not isinstance(raw_variant, dict):
                raise TypeError("each variant must be an object")
            variants.append(
                ArchiveVariant(
                    mode=ArchiveMode(str(raw_variant.get("mode", ""))),
                    preset=str(raw_variant.get("preset", "")),
                    variant_id=_required_uuid(raw_variant.get("variant_id"), "variant_id"),
                )
            )
        plans.append(
            ArchiveItemPlan(
                url=str(raw_plan.get("url", "")),
                variants=tuple(variants),
                item_id=_required_uuid(raw_plan.get("item_id"), "item_id"),
            )
        )
    return plans


def _archive_output_roots(payload: dict[str, object]) -> dict[str, Path]:
    """Decode separate media roots, retaining the legacy common-root input."""
    raw_roots = payload.get("output_roots")
    if raw_roots is None:
        raw_root = payload.get("output_root")
        if not isinstance(raw_root, str) or not raw_root.strip():
            raise TypeError("output_roots must contain non-blank video and audio paths")
        return {"video": Path(raw_root).expanduser(), "audio": Path(raw_root).expanduser()}
    if not isinstance(raw_roots, dict):
        raise TypeError("output_roots must be an object")
    roots: dict[str, Path] = {}
    for mode in ("video", "audio"):
        value = raw_roots.get(mode)
        if not isinstance(value, str) or not value.strip():
            raise TypeError(f"output_roots.{mode} must be a non-blank string")
        roots[mode] = Path(value).expanduser()
    return roots


def _archive_payload(payload: dict[str, object]) -> dict[str, object]:
    """Execute fixture or production archive work through the core service."""
    plans = _archive_plans(payload)
    roots = _archive_output_roots(payload)
    archive_file_value = payload.get("archive_file")
    if not isinstance(archive_file_value, str) or not archive_file_value.strip():
        raise TypeError("archive_file must be a non-blank string")
    archive_file = Path(archive_file_value).expanduser()
    history_store = HistoryStore(archive_file.parent / "history.jsonl", archive_file.parent / "history.md")

    fixture_results: dict[UUID, dict[str, object]] = {}
    if payload.get("fixture_archive") is True:
        raw_results = payload.get("fixture_results", [])
        if not isinstance(raw_results, list):
            raise TypeError("fixture_results must be an array")
        for raw_result in raw_results:
            if not isinstance(raw_result, dict):
                raise TypeError("each fixture result must be an object")
            variant_id = _required_uuid(raw_result.get("variant_id"), "variant_id")
            if variant_id in fixture_results:
                raise ValueError("fixture results must have unique variant identity")
            fixture_results[variant_id] = raw_result

    timeout_value = payload.get("timeout_seconds")
    if timeout_value is not None and not isinstance(timeout_value, (int, float, str)):
        raise TypeError("timeout_seconds must be numeric")
    timeout = float(timeout_value) if timeout_value is not None else None
    cookie_value = payload.get("cookie_file")
    if cookie_value is not None and (not isinstance(cookie_value, str) or not cookie_value.strip()):
        raise TypeError("cookie_file must be a non-blank string")
    cookie_file = Path(cookie_value).expanduser() if isinstance(cookie_value, str) else None
    job_id = uuid4()
    items: list[ArchiveItemResult] = []
    downloader = FixtureDownloader(fixture_results) if fixture_results or payload.get("fixture_archive") is True else YtDlpDownloader()
    for request in [request for plan in plans for request in plan.to_requests()]:
        config = ArchiveConfig(
            preset=cast(PresetName, request.preset),
            output_root=roots[request.mode.value],
            archive_file=archive_file,
            cookie_file=cookie_file,
            timeout_seconds=timeout,
        )
        result = ArchiveService(downloader, history_store).run([request], config, job_id=job_id)
        items.extend(result.items)
    return _preview_payload(ArchiveJobResult(job_id=job_id, items=tuple(items)))


def serve(input_stream: TextIO, output_stream: TextIO) -> None:
    """Read bridge requests and write exactly one response per input line.

    Args:
        input_stream: Text stream containing one JSON request per line.
        output_stream: Text stream receiving one JSON response per line.
    """
    for line in input_stream:
        if not line.strip():
            continue
        try:
            request = decode_request(line)
            if request.operation == "inspect":
                try:
                    fixture = _fixture_metadata(request.payload)
                    inspector = FixtureInspector(fixture) if fixture is not None else YtDlpMetadataInspector()
                    timeout_value = request.payload.get("timeout_seconds")
                    timeout = float(timeout_value) if timeout_value is not None else None
                    result = InspectUrl(inspector).run(str(request.payload.get("url", "")), timeout)
                    response = BridgeResponse(
                        request_id=request.request_id, ok=True, payload=_inspection_payload(result)
                    )
                except (TypeError, ValueError) as error:
                    response = BridgeResponse(
                        request_id=request.request_id,
                        ok=False,
                        error=BridgeError(code="invalid_request", message=str(error)),
                    )
            elif request.operation == "preview":
                try:
                    result = PreviewArchive().run(_preview_requests(request.payload))
                    response = BridgeResponse(request_id=request.request_id, ok=True, payload=_preview_payload(result))
                except (TypeError, ValueError) as error:
                    response = BridgeResponse(
                        request_id=request.request_id,
                        ok=False,
                        error=BridgeError(code="invalid_request", message=str(error)),
                    )
            elif request.operation == "preflight":
                try:
                    response = BridgeResponse(
                        request_id=request.request_id,
                        ok=True,
                        payload=_preflight_payload(request.payload),
                    )
                except (TypeError, ValueError, OSError) as error:
                    response = BridgeResponse(
                        request_id=request.request_id,
                        ok=False,
                        error=BridgeError(code="invalid_request", message=str(error)),
                    )
            elif request.operation == "archive":
                try:
                    response = BridgeResponse(
                        request_id=request.request_id,
                        ok=True,
                        payload=_archive_payload(request.payload),
                    )
                except RuntimeError as error:
                    response = BridgeResponse(
                        request_id=request.request_id,
                        ok=False,
                        error=BridgeError(code="archive_unavailable", message=str(error)),
                    )
                except (TypeError, ValueError, OSError) as error:
                    response = BridgeResponse(
                        request_id=request.request_id,
                        ok=False,
                        error=BridgeError(code="invalid_request", message=str(error)),
                    )
            else:
                response = BridgeResponse(
                    request_id=request.request_id,
                    ok=False,
                    error=BridgeError(
                        code="not_implemented", message=f"Operation '{request.operation}' is not implemented"
                    ),
                )
        except ValueError:
            response = BridgeResponse(
                request_id=_NULL_REQUEST_ID,
                ok=False,
                error=BridgeError(code="invalid_request", message="Request is not valid bridge JSON"),
            )
        output_stream.write(encode_response(response) + "\n")
        output_stream.flush()


def main() -> int:
    """Run the bridge using standard input and output."""
    serve(sys.stdin, sys.stdout)
    return 0


if __name__ == "__main__":
    sys.exit(main())
