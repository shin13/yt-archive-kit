# Path: packages/yt_archive_core/src/yt_archive_core/infrastructure/yt_dlp.py
# Brief: Build safe yt-dlp argument lists from validated archive requests.

"""yt-dlp command construction without shell execution."""

from __future__ import annotations

from yt_archive_core.config import ArchiveConfig
from yt_archive_core.domain import ArchiveMode, ArchiveRequest


class YtDlpCommandBuilder:
    """Build yt-dlp commands for supported archive presets."""

    def build(self, request: ArchiveRequest, config: ArchiveConfig) -> list[str]:
        """Build an argument list for one archive request.

        Args:
            request: Validated domain request.
            config: Validated adapter configuration.

        Returns:
            Executable argument list suitable for subprocess APIs.

        Raises:
            ValueError: If the preset and archive mode are incompatible.
        """
        self._validate_mode(request, config)
        command = ["yt-dlp"]
        if request.mode is ArchiveMode.VIDEO:
            command.extend(["-f", "bv*[height<=720]+ba/b[height<=720]"])
        else:
            command.extend(["-f", "bestaudio", "--extract-audio", "--audio-format", "mp3", "--audio-quality", "0"])

        command.extend(["-o", self._output_template(request, config)])
        command.extend(["--download-archive", str(config.archive_file)])
        command.extend(
            [
                "--retries",
                str(config.retry.retries),
                "--fragment-retries",
                str(config.retry.fragment_retries),
                "--retry-sleep",
                str(config.retry.retry_sleep_seconds),
            ]
        )
        if request.mode is ArchiveMode.VIDEO and config.subtitle.enabled:
            command.extend(
                [
                    "--write-subs",
                    "--sub-lang",
                    ",".join(config.subtitle.languages),
                    "--convert-subs",
                    config.subtitle.format,
                ]
            )
            if config.subtitle.embed:
                command.append("--embed-subs")
        if request.mode is ArchiveMode.VIDEO and config.embed_thumbnail:
            command.append("--embed-thumbnail")
        if config.cookie_file is not None:
            command.extend(["--cookies", str(config.cookie_file)])
        command.append("--ignore-errors")
        command.append("--no-quiet")
        command.extend(
            ["--print", "before_dl:YTAK_ITEM_START\t%(webpage_url)s\t%(filepath)s\t%(playlist_index)s\t%(n_entries)s"]
        )
        command.extend(
            ["--print", "after_move:YTAK_ITEM\t%(webpage_url)s\t%(filepath)s\t%(playlist_index)s\t%(n_entries)s"]
        )
        command.append(request.url)
        return command

    @staticmethod
    def _validate_mode(request: ArchiveRequest, config: ArchiveConfig) -> None:
        """Ensure the selected preset matches the archive mode."""
        if request.preset != config.preset:
            raise ValueError(f"request preset {request.preset!r} does not match config preset {config.preset!r}")
        expected_mode = ArchiveMode.VIDEO if config.preset == "video_720p" else ArchiveMode.AUDIO
        if request.mode is not expected_mode:
            raise ValueError(f"preset {config.preset!r} is incompatible with mode {request.mode.value!r}")

    @staticmethod
    def _output_template(request: ArchiveRequest, config: ArchiveConfig) -> str:
        """Return a stable output template rooted under the configured directory."""
        if request.mode is ArchiveMode.VIDEO:
            return str(config.output_root / "%(uploader)s" / "%(title)s.%(ext)s")
        return str(config.output_root / "%(title)s_%(uploader)s.%(ext)s")
