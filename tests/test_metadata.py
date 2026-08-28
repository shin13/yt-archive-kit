# Path: tests/test_metadata.py
# Brief: Verify yt-dlp metadata inspection without downloads.

import json

import pytest
from yt_archive_core.infrastructure.metadata import YtDlpMetadataInspector
from yt_archive_core.ports import MetadataInspectionError, ProcessResult


class FakeRunner:
    """Return one deterministic process result without starting a subprocess."""

    def __init__(self, result: ProcessResult) -> None:
        """Store the process result and initialize captured calls."""
        self.result = result
        self.calls: list[tuple[list[str], float | None, object | None]] = []

    def run(self, command: list[str], timeout_seconds: float | None = None, cwd=None) -> ProcessResult:
        """Capture the command and return the configured result."""
        self.calls.append((command, timeout_seconds, cwd))
        return self.result


def test_inspector_parses_video_metadata_without_download_flags():
    """The inspector maps yt-dlp JSON and requests skip-download probing."""
    runner = FakeRunner(
        ProcessResult(
            returncode=0,
            stdout=json.dumps({"title": "Example", "uploader": "Channel", "webpage_url": "https://example.com/video"}),
            stderr="",
        )
    )

    metadata = YtDlpMetadataInspector(runner).inspect("https://example.com/video", timeout_seconds=12)

    assert metadata.title == "Example"
    assert metadata.channel == "Channel"
    command = runner.calls[0][0]
    assert command[:4] == ["yt-dlp", "--dump-single-json", "--skip-download", "--no-warnings"]
    assert "https://example.com/video" in command
    assert runner.calls[0][1] == 12


def test_inspector_maps_nonzero_process_to_stable_error():
    """A failed metadata probe returns an actionable adapter error."""
    runner = FakeRunner(ProcessResult(returncode=1, stdout="", stderr="Sign in to confirm you are not a bot"))

    with pytest.raises(MetadataInspectionError) as error:
        YtDlpMetadataInspector(runner).inspect("https://example.com/video")

    assert error.value.error_code == "authentication_required"
