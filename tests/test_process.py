# Path: tests/test_process.py
# Brief: Verify process ports and yt-dlp adapter lifecycle behavior.

import sys
from pathlib import Path
from typing import ClassVar

import pytest
from yt_archive_core.config import ArchiveConfig
from yt_archive_core.domain import ArchiveMode, ArchiveRequest
from yt_archive_core.infrastructure.downloader import YtDlpDownloader
from yt_archive_core.infrastructure.item_parser import parse_item_observations
from yt_archive_core.infrastructure.process import SubprocessRunner
from yt_archive_core.infrastructure.yt_dlp import YtDlpCommandBuilder
from yt_archive_core.ports import ProcessCancelledError, ProcessResult, ProcessTimeoutError


class FakeRunner:
    """Capture runner calls without starting an external process."""

    calls: ClassVar[list[tuple[list[str], float | None, Path | None]]] = []

    def run(self, command: list[str], timeout_seconds: float | None = None, cwd: Path | None = None) -> ProcessResult:
        """Record a call and return a successful fake result."""
        self.calls.append((command, timeout_seconds, cwd))
        return ProcessResult(returncode=0, stdout="ok", stderr="")


class WritingRunner(FakeRunner):
    """Create a fake output file to exercise output discovery."""

    def run(self, command: list[str], timeout_seconds: float | None = None, cwd: Path | None = None) -> ProcessResult:
        """Write a fake media file below the supplied working directory."""
        assert cwd is not None
        output = cwd / "result.mp4"
        output.write_bytes(b"test")
        return ProcessResult(returncode=0, stdout="ok", stderr="")


class UpdatingRunner(FakeRunner):
    """Update an existing fake output file."""

    def run(self, command: list[str], timeout_seconds: float | None = None, cwd: Path | None = None) -> ProcessResult:
        """Change an existing file below the working directory."""
        assert cwd is not None
        (cwd / "result.mp4").write_bytes(b"updated")
        return ProcessResult(returncode=0, stdout="ok", stderr="")


def make_request() -> ArchiveRequest:
    """Build a valid request for adapter tests."""
    return ArchiveRequest("https://example.com/video", ArchiveMode.VIDEO, "video_720p")


def make_config(tmp_path: Path, dry_run: bool = False) -> ArchiveConfig:
    """Build a valid configuration for adapter tests."""
    return ArchiveConfig(
        preset="video_720p",
        output_root=tmp_path / "nested" / "output",
        archive_file=tmp_path / "nested" / "archive.txt",
        timeout_seconds=12,
        dry_run=dry_run,
    )


def test_downloader_injects_command_and_timeout(tmp_path: Path):
    """The adapter passes built command, timeout, and cwd to the runner."""
    runner = FakeRunner()
    runner.calls.clear()
    result = YtDlpDownloader(runner=runner).download(make_request(), make_config(tmp_path))

    assert result.returncode == 0
    command, timeout_seconds, cwd = runner.calls[0]
    assert command[0] == "yt-dlp"
    assert command[-1] == "https://example.com/video"
    assert timeout_seconds == 12
    assert cwd == tmp_path / "nested" / "output"
    assert cwd is not None
    assert cwd.exists()
    assert (tmp_path / "nested").exists()


def test_downloader_dry_run_does_not_call_runner(tmp_path: Path):
    """Dry-run returns success without creating output or starting a process."""
    runner = FakeRunner()
    runner.calls.clear()
    config = make_config(tmp_path, dry_run=True)

    result = YtDlpDownloader(runner=runner).download(make_request(), config)

    assert result.returncode == 0
    assert runner.calls == []
    assert not config.output_root.exists()


def test_downloader_fails_before_process_when_ffmpeg_is_missing(tmp_path: Path, monkeypatch: pytest.MonkeyPatch):
    """Real archive runs fail fast when the muxing tool is unavailable."""
    monkeypatch.setattr("yt_archive_core.infrastructure.downloader.shutil.which", lambda name: None)

    with pytest.raises(FileNotFoundError, match="ffmpeg"):
        YtDlpDownloader(runner=FakeRunner()).download(make_request(), make_config(tmp_path))


def test_downloader_reports_new_output_paths(tmp_path: Path):
    """New files below output root are returned with the process result."""
    config = make_config(tmp_path)
    result = YtDlpDownloader(runner=WritingRunner()).download(make_request(), config)

    assert result.output_paths == (config.output_root / "result.mp4",)


def test_downloader_reports_updated_output_paths(tmp_path: Path):
    """Updated files are included in output paths."""
    config = make_config(tmp_path)
    config.output_root.mkdir(parents=True)
    (config.output_root / "result.mp4").write_bytes(b"old")

    result = YtDlpDownloader(runner=UpdatingRunner()).download(make_request(), config)

    assert result.output_paths == (config.output_root / "result.mp4",)


def test_downloader_ignores_empty_output_files(tmp_path: Path):
    """Empty output files do not count as valid archive outputs."""
    config = make_config(tmp_path)
    config.output_root.mkdir(parents=True)

    class EmptyRunner(FakeRunner):
        """Create an empty output file."""

        def run(
            self, command: list[str], timeout_seconds: float | None = None, cwd: Path | None = None
        ) -> ProcessResult:
            """Write an empty file below the working directory."""
            assert cwd is not None
            (cwd / "empty.mp4").touch()
            return ProcessResult(returncode=0, stdout="ok", stderr="")

    result = YtDlpDownloader(runner=EmptyRunner()).download(make_request(), config)

    assert result.output_paths == ()


def test_downloader_ignores_obsolete_json_item_observations(tmp_path: Path):
    """The parser accepts only the producer's tab-delimited protocol."""
    config = make_config(tmp_path)

    class ItemRunner(FakeRunner):
        """Return one structured item observation."""

        def run(
            self, command: list[str], timeout_seconds: float | None = None, cwd: Path | None = None
        ) -> ProcessResult:
            """Return an item event in mixed process output."""
            return ProcessResult(0, 'progress\nYTAK_ITEM\t{"url":"https://example.com/item"}', "")

    result = YtDlpDownloader(runner=ItemRunner()).download(make_request(), config)

    assert result.item_results == ()


def test_downloader_parses_tab_item_observations(tmp_path: Path):
    """The yt-dlp print template format is parsed into an item result."""
    config = make_config(tmp_path)

    class TabItemRunner(FakeRunner):
        """Return one tab-delimited item event."""

        def run(
            self, command: list[str], timeout_seconds: float | None = None, cwd: Path | None = None
        ) -> ProcessResult:
            """Return a simulated after-move event."""
            return ProcessResult(0, "YTAK_ITEM\thttps://example.com/item\t/tmp/item.mp4\t3\t5", "")

    result = YtDlpDownloader(runner=TabItemRunner()).download(make_request(), config)

    assert result.item_results[0].url == "https://example.com/item"
    assert result.item_results[0].output_paths == (Path("/tmp/item.mp4"),)
    assert result.item_results[0].playlist_index == 3
    assert result.item_results[0].playlist_item_count == 5


def test_item_parser_turns_archive_skip_lines_into_items():
    """Archive skips become explicit item observations."""
    observations = parse_item_observations("[download] abc123: Example has already been recorded in the archive")

    assert len(observations) == 1
    assert observations[0].event == "skipped"
    assert observations[0].archive_skipped
    assert observations[0].url == "https://www.youtube.com/watch?v=abc123"


def test_command_templates_round_trip_through_item_parser(tmp_path: Path):
    """Command builder output uses delimiters consumed by the item parser."""
    config = make_config(tmp_path)
    command = YtDlpCommandBuilder().build(make_request(), config)
    templates = [command[index + 1] for index, value in enumerate(command) if value == "--print"]
    stdout = "\n".join(
        template.split(":", 1)[1]
        .replace("%(webpage_url)s", "https://example.com/item")
        .replace("%(filepath)s", "/tmp/item.mp4")
        .replace("%(playlist_index)s", "1")
        .replace("%(n_entries)s", "1")
        for template in templates
    )

    observations = parse_item_observations(stdout)

    assert [observation.event for observation in observations] == ["started", "completed"]


def test_downloader_pairs_start_and_completion_events(tmp_path: Path):
    """A started item without completion retains its exact URL."""
    config = make_config(tmp_path)

    class EventRunner(FakeRunner):
        """Return start events with only one completion."""

        def run(
            self, command: list[str], timeout_seconds: float | None = None, cwd: Path | None = None
        ) -> ProcessResult:
            """Return simulated before-download and after-move events."""
            return ProcessResult(
                0,
                "YTAK_ITEM_START\thttps://example.com/one\tignored\t1\t2\n"
                "YTAK_ITEM_START\thttps://example.com/two\tignored\t2\t2\n"
                "YTAK_ITEM\thttps://example.com/one\t/tmp/one.mp4\t1\t2",
                "",
            )

    result = YtDlpDownloader(runner=EventRunner()).download(make_request(), config)

    assert [item.url for item in result.item_results] == ["https://example.com/one", "https://example.com/two"]
    assert result.item_results[1].partial_failure
    assert result.item_results[1].returncode == 1


def test_subprocess_runner_translates_timeout(monkeypatch):
    """The subprocess adapter stops a command that exceeds its timeout."""
    with pytest.raises(ProcessTimeoutError, match="timed out"):
        SubprocessRunner().run([sys.executable, "-c", "import time; time.sleep(1)"], timeout_seconds=0.01)


def test_subprocess_runner_translates_keyboard_interrupt(monkeypatch):
    """User interruption becomes a cancellation port error."""

    class InterruptingProcess:
        """Fake process that records termination after interruption."""

        pid = 12345
        terminated = False
        communicate_calls = 0

        def communicate(self, timeout=None):
            """Raise interruption before process completion."""
            self.communicate_calls += 1
            if self.communicate_calls == 1:
                raise KeyboardInterrupt
            return "", ""

        def poll(self):
            """Report that the fake process is still running."""
            return None if not self.terminated else 0

        def wait(self, timeout=None):
            """Finish after termination."""
            self.terminated = True
            return 0

        def terminate(self):
            """Record fallback termination."""
            self.terminated = True

        def kill(self):
            """Record fallback kill."""
            self.terminated = True

    process = InterruptingProcess()

    def make_process(*args, **kwargs):
        """Return the interrupting process fake."""
        return process

    monkeypatch.setattr("subprocess.Popen", make_process)
    monkeypatch.setattr("os.killpg", lambda *args: setattr(process, "terminated", True))
    with pytest.raises(ProcessCancelledError, match="cancelled"):
        SubprocessRunner().run(["yt-dlp"])
    assert process.terminated
