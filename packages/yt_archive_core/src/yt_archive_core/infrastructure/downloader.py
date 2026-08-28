# Path: packages/yt_archive_core/src/yt_archive_core/infrastructure/downloader.py
# Brief: Adapt archive requests to the yt-dlp process runner.

"""yt-dlp downloader adapter."""

from __future__ import annotations

import shutil
from pathlib import Path

from yt_archive_core.config import ArchiveConfig
from yt_archive_core.domain import ArchiveRequest
from yt_archive_core.infrastructure.diagnostics import is_archive_skipped
from yt_archive_core.infrastructure.item_parser import parse_item_observations
from yt_archive_core.infrastructure.process import SubprocessRunner
from yt_archive_core.infrastructure.yt_dlp import YtDlpCommandBuilder
from yt_archive_core.ports import ProcessItemResult, ProcessResult, ProcessRunnerPort


class YtDlpDownloader:
    """Build and execute yt-dlp commands through an injected process port."""

    def __init__(
        self, runner: ProcessRunnerPort | None = None, command_builder: YtDlpCommandBuilder | None = None
    ) -> None:
        """Initialize the downloader adapter.

        Args:
            runner: Process implementation; defaults to ``SubprocessRunner``.
            command_builder: Command builder; defaults to ``YtDlpCommandBuilder``.
        """
        self._runner = runner or SubprocessRunner()
        self._command_builder = command_builder or YtDlpCommandBuilder()

    def download(self, request: ArchiveRequest, config: ArchiveConfig) -> ProcessResult:
        """Execute one archive request.

        Args:
            request: Validated source URL, mode, and preset.
            config: Validated runtime configuration.

        Returns:
            Captured yt-dlp process result.

        Raises:
            FileNotFoundError: If yt-dlp is unavailable.
            TimeoutError: If the configured timeout is exceeded.
            ValueError: If request and configuration are incompatible.
        """
        command = self._command_builder.build(request, config)
        if config.dry_run:
            return ProcessResult(returncode=0, stdout="", stderr="")
        if shutil.which("ffmpeg") is None:
            raise FileNotFoundError("ffmpeg is required for archive processing; install it and ensure it is on PATH")
        config.output_root.mkdir(parents=True, exist_ok=True)
        config.archive_file.parent.mkdir(parents=True, exist_ok=True)
        before = _file_snapshot(config.output_root)
        result = self._runner.run(command, timeout_seconds=config.timeout_seconds, cwd=config.output_root)
        after = _file_snapshot(config.output_root)
        events = parse_item_observations(result.stdout)
        return ProcessResult(
            result.returncode,
            result.stdout,
            result.stderr,
            tuple(sorted(path for path, signature in after.items() if before.get(path) != signature)),
            is_archive_skipped(result.stdout, result.stderr),
            _pair_item_events(events, result.returncode),
        )


def _file_snapshot(root: Path) -> dict[Path, tuple[int, int]]:
    """Return regular file size and nanosecond mtime below an output root."""
    snapshot: dict[Path, tuple[int, int]] = {}
    for path in root.rglob("*"):
        if path.is_symlink():
            continue
        try:
            stat = path.stat()
        except OSError:
            continue
        if path.is_file() and stat.st_size > 0:
            snapshot[path] = (stat.st_size, stat.st_mtime_ns)
    return snapshot


def _pair_item_events(events: tuple[ProcessItemResult, ...], process_returncode: int) -> tuple[ProcessItemResult, ...]:
    """Pair start and completion events, preserving failures without completion."""
    starts = [event for event in events if event.event == "started"]
    completions = [event for event in events if event.event == "completed"]
    if not starts:
        return events
    paired: list[ProcessItemResult] = []
    for start in starts:
        completion = next(
            (event for event in completions if event.playlist_index == start.playlist_index and event.url == start.url),
            None,
        )
        if completion is not None:
            paired.append(completion)
        else:
            paired.append(
                ProcessItemResult(
                    url=start.url,
                    returncode=process_returncode or 1,
                    stderr="Playlist item produced no completion event.",
                    partial_failure=True,
                    playlist_index=start.playlist_index,
                    playlist_item_count=start.playlist_item_count,
                )
            )
    return tuple(paired)
