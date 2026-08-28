# Path: apps/cli/src/ytak_cli/bridge.py
# Brief: Serve the versioned local JSON bridge over standard streams.

"""Line-oriented local bridge transport for native adapters."""

from __future__ import annotations

import sys
from typing import TextIO
from uuid import UUID

from yt_archive_core.application import InspectUrl, PreviewArchive
from yt_archive_core.domain import (
    ArchiveItemPlan,
    ArchiveJobResult,
    ArchiveMode,
    ArchiveRequest,
    ArchiveVariant,
    InspectionResult,
    MediaMetadata,
)
from yt_archive_core.infrastructure.metadata import YtDlpMetadataInspector
from yt_archive_core.ports import MetadataInspectionError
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
