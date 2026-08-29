# Path: tests/test_bridge.py
# Brief: Verify the local bridge process contract.

import io
import json
import os
import subprocess
import sys
from datetime import UTC, datetime, timedelta
from pathlib import Path
from unittest.mock import patch
from uuid import uuid4

from yt_archive_core.config import ArchiveConfig
from yt_archive_core.domain import ArchiveRequest, MediaMetadata
from yt_archive_core.history import HistoryRecord, HistoryStore
from yt_archive_core.ports import MetadataInspectionError, ProcessResult
from ytak_cli.bridge import serve


class UnavailableInspector:
    """Simulate an unavailable production metadata adapter."""

    def inspect(self, url: str, timeout_seconds: float | None = None) -> MediaMetadata:
        """Raise the stable adapter error used by the application layer."""
        raise MetadataInspectionError("inspection_unavailable", "not configured")


class ProductionDownloader:
    """Provide deterministic process evidence for the production bridge seam test."""

    def __init__(self, output_path: Path) -> None:
        """Store the output path used as downloader evidence."""
        self.output_path = output_path
        self.output_roots: list[Path] = []

    def download(self, request: ArchiveRequest, config: ArchiveConfig) -> ProcessResult:
        """Return successful output evidence without contacting a network service."""
        self.output_roots.append(config.output_root)
        output_path = config.output_root / self.output_path.name
        output_path.parent.mkdir(parents=True, exist_ok=True)
        output_path.write_bytes(b"production seam output")
        return ProcessResult(returncode=0, stdout="", stderr="", output_paths=(output_path,))


def test_bridge_rejects_archive_request_without_required_configuration():
    """Archive requests without plans and paths return a stable validation error."""
    request_id = uuid4()
    input_stream = io.StringIO(
        json.dumps({"protocol_version": 1, "request_id": str(request_id), "operation": "archive", "payload": {}}) + "\n"
    )
    output_stream = io.StringIO()

    serve(input_stream, output_stream)

    response = json.loads(output_stream.getvalue())
    assert response["request_id"] == str(request_id)
    assert response["ok"] is False
    assert response["error"]["code"] == "invalid_request"


def test_bridge_production_archive_delegates_to_core_downloader(tmp_path: Path):
    """Non-fixture archive requests use mode-specific production roots."""
    item_id = uuid4()
    variant_id = uuid4()
    audio_variant_id = uuid4()
    request = {
        "protocol_version": 1,
        "request_id": str(uuid4()),
        "operation": "archive",
        "payload": {
            "output_roots": {
                "video": str(tmp_path / "video"),
                "audio": str(tmp_path / "audio"),
            },
            "archive_file": str(tmp_path / "archive.txt"),
            "plans": [
                {
                    "item_id": str(item_id),
                    "url": "https://example.com/video",
                    "variants": [
                        {"variant_id": str(variant_id), "mode": "video", "preset": "video_720p"},
                        {"variant_id": str(audio_variant_id), "mode": "audio", "preset": "audio_mp3"},
                    ],
                }
            ],
        },
    }
    output_stream = io.StringIO()
    downloader = ProductionDownloader(tmp_path / "media" / "output.mp4")

    with patch("ytak_cli.bridge.YtDlpDownloader", return_value=downloader) as factory:
        serve(io.StringIO(json.dumps(request) + "\n"), output_stream)

    response = json.loads(output_stream.getvalue())
    assert response["ok"] is True
    assert response["payload"]["status"] == "succeeded"
    assert [item["variant_id"] for item in response["payload"]["items"]] == [
        str(variant_id),
        str(audio_variant_id),
    ]
    assert downloader.output_roots == [tmp_path / "video", tmp_path / "audio"]
    factory.assert_called_once_with()


def test_bridge_returns_protocol_error_for_malformed_input():
    """Malformed input produces a machine-readable error and no traceback."""
    output_stream = io.StringIO()

    serve(io.StringIO("not-json\n"), output_stream)

    response = json.loads(output_stream.getvalue())
    assert response["request_id"] == "00000000-0000-0000-0000-000000000000"
    assert response["error"]["code"] == "invalid_request"


def test_bridge_inspect_returns_explicit_fixture_metadata():
    """Inspect returns structured metadata only when a fixture is supplied."""
    request_id = uuid4()
    input_stream = io.StringIO(
        json.dumps(
            {
                "protocol_version": 1,
                "request_id": str(request_id),
                "operation": "inspect",
                "payload": {
                    "url": "https://example.com/video",
                    "fixture_metadata": {"title": "Example", "channel": "Channel"},
                },
            }
        )
        + "\n"
    )
    output_stream = io.StringIO()

    serve(input_stream, output_stream)

    response = json.loads(output_stream.getvalue())
    assert response["ok"] is True
    assert response["payload"]["status"] == "succeeded"
    assert response["payload"]["metadata"]["title"] == "Example"


def test_bridge_inspect_without_fixture_is_explicitly_unavailable():
    """The bridge does not present mock metadata as real inspection."""
    request_id = uuid4()
    input_stream = io.StringIO(
        json.dumps(
            {
                "protocol_version": 1,
                "request_id": str(request_id),
                "operation": "inspect",
                "payload": {"url": "https://example.com/video"},
            }
        )
        + "\n"
    )
    output_stream = io.StringIO()

    with patch(
        "ytak_cli.bridge.YtDlpMetadataInspector",
        return_value=UnavailableInspector(),
    ):
        serve(input_stream, output_stream)

    response = json.loads(output_stream.getvalue())
    assert response["ok"] is True
    assert response["payload"]["status"] == "failed"
    assert response["payload"]["error_code"] == "inspection_unavailable"


def test_bridge_module_process_handles_inspect_request():
    """The installed bridge executable returns one response without traceback."""
    request = {
        "protocol_version": 1,
        "request_id": str(uuid4()),
        "operation": "inspect",
        "payload": {
            "url": "https://example.com/video",
            "fixture_metadata": {"title": "Example", "channel": "Channel"},
        },
    }

    process = subprocess.run(
        [sys.executable, "-m", "ytak_cli.bridge"],
        input=json.dumps(request) + "\n",
        capture_output=True,
        text=True,
        check=False,
    )

    assert process.returncode == 0
    assert process.stderr == ""
    assert json.loads(process.stdout)["payload"]["metadata"]["channel"] == "Channel"


def test_bridge_preview_returns_core_dry_run_result():
    """Preview returns a non-executing core result through the bridge."""
    request = {
        "protocol_version": 1,
        "request_id": str(uuid4()),
        "operation": "preview",
        "payload": {"url": "https://example.com/video", "mode": "video", "preset": "video_720p"},
    }
    output_stream = io.StringIO()

    serve(io.StringIO(json.dumps(request) + "\n"), output_stream)

    response = json.loads(output_stream.getvalue())
    assert response["ok"] is True
    assert response["payload"]["status"] == "skipped"
    assert response["payload"]["items"][0]["message"] == "preview; no download started"


def test_bridge_preview_accepts_parent_plan_with_multiple_variants():
    """Preview returns child identities and parent aggregation for one plan."""
    item_id = uuid4()
    video_variant_id = uuid4()
    audio_variant_id = uuid4()
    request = {
        "protocol_version": 1,
        "request_id": str(uuid4()),
        "operation": "preview",
        "payload": {
            "plans": [
                {
                    "item_id": str(item_id),
                    "url": "https://example.com/video",
                    "variants": [
                        {"variant_id": str(video_variant_id), "mode": "video", "preset": "video_720p"},
                        {"variant_id": str(audio_variant_id), "mode": "audio", "preset": "audio_mp3"},
                    ],
                }
            ]
        },
    }
    output_stream = io.StringIO()

    serve(io.StringIO(json.dumps(request) + "\n"), output_stream)

    response = json.loads(output_stream.getvalue())
    payload = response["payload"]
    assert response["ok"] is True
    assert [(item["item_id"], item["variant_id"]) for item in payload["items"]] == [
        (str(item_id), str(video_variant_id)),
        (str(item_id), str(audio_variant_id)),
    ]
    assert payload["parents"] == [
        {
            "item_id": str(item_id),
            "status": "skipped",
            "variant_ids": [str(video_variant_id), str(audio_variant_id)],
        }
    ]


def test_bridge_preview_rejects_plan_with_duplicate_variant_identity():
    """Invalid parent plans produce a stable transport error."""
    item_id = uuid4()
    variant_id = uuid4()
    request = {
        "protocol_version": 1,
        "request_id": str(uuid4()),
        "operation": "preview",
        "payload": {
            "plans": [
                {
                    "item_id": str(item_id),
                    "url": "https://example.com/video",
                    "variants": [
                        {"variant_id": str(variant_id), "mode": "video", "preset": "video_720p"},
                        {"variant_id": str(variant_id), "mode": "audio", "preset": "audio_mp3"},
                    ],
                }
            ]
        },
    }
    output_stream = io.StringIO()

    serve(io.StringIO(json.dumps(request) + "\n"), output_stream)

    response = json.loads(output_stream.getvalue())
    assert response["ok"] is False
    assert response["error"]["code"] == "invalid_request"


def test_bridge_preflight_returns_per_variant_skip_and_ready_decisions(tmp_path: Path):
    """Preflight maps canonical history presence to child decisions."""
    output_path = tmp_path / "video.mp4"
    output_path.touch()
    store = HistoryStore(tmp_path / "history.jsonl")
    started_at = datetime(2026, 1, 1, tzinfo=UTC)
    store.append(
        HistoryRecord(
            job_id=uuid4(),
            item_id=uuid4(),
            url="https://example.com/video",
            mode="video",
            preset="video_720p",
            status="succeeded",
            output_paths=[str(output_path)],
            started_at=started_at,
            finished_at=started_at + timedelta(seconds=1),
        )
    )
    item_id = uuid4()
    video_variant_id = uuid4()
    audio_variant_id = uuid4()
    request = {
        "protocol_version": 1,
        "request_id": str(uuid4()),
        "operation": "preflight",
        "payload": {
            "plans": [
                {
                    "item_id": str(item_id),
                    "url": "https://example.com/video",
                    "variants": [
                        {"variant_id": str(video_variant_id), "mode": "video", "preset": "video_720p"},
                        {"variant_id": str(audio_variant_id), "mode": "audio", "preset": "audio_mp3"},
                    ],
                }
            ]
        },
    }
    output_stream = io.StringIO()

    with patch.dict(os.environ, {"YTAK_DATA_HOME": str(tmp_path)}):
        serve(io.StringIO(json.dumps(request) + "\n"), output_stream)

    decisions = json.loads(output_stream.getvalue())["payload"]["plans"][0]["decisions"]
    assert decisions == [
        {"variant_id": str(video_variant_id), "disposition": "skip", "message": "already archived"},
        {"variant_id": str(audio_variant_id), "disposition": "ready", "message": None},
    ]


def test_bridge_preflight_requires_boolean_replace_flag():
    """Invalid replace policy is rejected instead of being coerced."""
    request = {
        "protocol_version": 1,
        "request_id": str(uuid4()),
        "operation": "preflight",
        "payload": {"plans": [], "replace": "yes"},
    }
    output_stream = io.StringIO()

    serve(io.StringIO(json.dumps(request) + "\n"), output_stream)

    response = json.loads(output_stream.getvalue())
    assert response["ok"] is False
    assert response["error"]["code"] == "invalid_request"


def test_bridge_preflight_allows_archived_variant_with_explicit_replace(tmp_path: Path):
    """An explicit replace request changes an archived variant to ready."""
    output_path = tmp_path / "video.mp4"
    output_path.touch()
    store = HistoryStore(tmp_path / "history.jsonl")
    started_at = datetime(2026, 1, 1, tzinfo=UTC)
    store.append(
        HistoryRecord(
            job_id=uuid4(),
            item_id=uuid4(),
            url="https://example.com/video",
            mode="video",
            preset="video_720p",
            status="succeeded",
            output_paths=[str(output_path)],
            started_at=started_at,
            finished_at=started_at + timedelta(seconds=1),
        )
    )
    item_id = uuid4()
    variant_id = uuid4()
    request = {
        "protocol_version": 1,
        "request_id": str(uuid4()),
        "operation": "preflight",
        "payload": {
            "plans": [
                {
                    "item_id": str(item_id),
                    "url": "https://example.com/video",
                    "variants": [
                        {"variant_id": str(variant_id), "mode": "video", "preset": "video_720p"},
                    ],
                }
            ],
            "replace": True,
        },
    }
    output_stream = io.StringIO()

    with patch.dict(os.environ, {"YTAK_DATA_HOME": str(tmp_path)}):
        serve(io.StringIO(json.dumps(request) + "\n"), output_stream)

    decisions = json.loads(output_stream.getvalue())["payload"]["plans"][0]["decisions"]
    assert decisions == [
        {"variant_id": str(variant_id), "disposition": "ready", "message": "replace confirmed"},
    ]


def test_bridge_fixture_archive_runs_core_and_persists_mixed_results(tmp_path: Path):
    """Explicit fixture archive preserves child identities and history outcomes."""
    item_id = uuid4()
    video_variant_id = uuid4()
    audio_variant_id = uuid4()
    request = {
        "protocol_version": 1,
        "request_id": str(uuid4()),
        "operation": "archive",
        "payload": {
            "fixture_archive": True,
            "output_roots": {
                "video": str(tmp_path / "video"),
                "audio": str(tmp_path / "audio"),
            },
            "archive_file": str(tmp_path / "archive.txt"),
            "plans": [
                {
                    "item_id": str(item_id),
                    "url": "https://example.com/video",
                    "variants": [
                        {"variant_id": str(video_variant_id), "mode": "video", "preset": "video_720p"},
                        {"variant_id": str(audio_variant_id), "mode": "audio", "preset": "audio_mp3"},
                    ],
                }
            ],
            "fixture_results": [
                {"variant_id": str(video_variant_id), "status": "succeeded"},
                {"variant_id": str(audio_variant_id), "status": "failed"},
            ],
        },
    }
    output_stream = io.StringIO()

    serve(io.StringIO(json.dumps(request) + "\n"), output_stream)

    response = json.loads(output_stream.getvalue())
    assert response["ok"] is True
    payload = response["payload"]
    assert payload["status"] == "partial"
    assert [(item["variant_id"], item["status"]) for item in payload["items"]] == [
        (str(video_variant_id), "succeeded"),
        (str(audio_variant_id), "failed"),
    ]
    assert payload["parents"] == [
        {
            "item_id": str(item_id),
            "status": "partial",
            "variant_ids": [str(video_variant_id), str(audio_variant_id)],
        }
    ]
    records = HistoryStore(tmp_path / "history.jsonl").read()
    assert [record.variant_id for record in records] == [video_variant_id, audio_variant_id]
    assert Path(records[0].output_paths[0]).parent == tmp_path / "video"
