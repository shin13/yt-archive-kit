# Path: tests/test_config.py
# Brief: Verify archive configuration validation and yt-dlp command mapping.

from pathlib import Path

import pytest
from pydantic import ValidationError
from yt_archive_core.config import ArchiveConfig, PresetName, RetryPolicy
from yt_archive_core.domain import ArchiveMode, ArchiveRequest
from yt_archive_core.infrastructure.yt_dlp import YtDlpCommandBuilder


def make_config(preset: PresetName = "video_720p") -> ArchiveConfig:
    """Build a valid archive configuration for tests."""
    return ArchiveConfig(
        preset=preset,
        output_root=Path("/tmp/ytak/video"),
        archive_file=Path("/tmp/ytak/video.txt"),
        cookie_file=Path("/tmp/cookies.txt"),
    )


def make_request(mode: ArchiveMode = ArchiveMode.VIDEO, preset: PresetName = "video_720p") -> ArchiveRequest:
    """Build a valid archive request for tests."""
    return ArchiveRequest(
        url="https://example.com/video",
        mode=mode,
        preset=preset,
    )


def test_video_command_contains_video_options():
    """Video preset maps to video, subtitle, archive, retry, and cookie flags."""
    command = YtDlpCommandBuilder().build(make_request(), make_config())
    assert command[0] == "yt-dlp"
    assert command[command.index("-f") + 1] == "bv*[height<=720]+ba/b[height<=720]"
    assert "--write-subs" in command
    assert "--embed-subs" in command
    assert "--download-archive" in command
    assert "--cookies" in command
    assert "--ignore-errors" in command
    assert "--print" in command
    assert "--no-quiet" in command
    assert "before_dl:YTAK_ITEM_START\t%(webpage_url)s\t%(filepath)s\t%(playlist_index)s\t%(n_entries)s" in command
    assert "after_move:YTAK_ITEM\t%(webpage_url)s\t%(filepath)s\t%(playlist_index)s\t%(n_entries)s" in command
    assert "/tmp/ytak/video" in command[command.index("-o") + 1]
    assert "/tmp/ytak/video.txt" in command[command.index("--download-archive") + 1]
    assert command[-1] == "https://example.com/video"


def test_audio_command_contains_mp3_options():
    """Audio preset maps to MP3 extraction options."""
    request = make_request(ArchiveMode.AUDIO, "audio_mp3")
    command = YtDlpCommandBuilder().build(request, make_config("audio_mp3"))
    assert "bestaudio" in command
    assert "--extract-audio" in command
    assert "--audio-format" in command
    assert "mp3" in command
    assert "--write-subs" not in command


def test_output_template_groups_by_uploader_and_playlist():
    """Both media modes use uploader and optional playlist folders."""
    video_command = YtDlpCommandBuilder().build(make_request(), make_config())
    audio_command = YtDlpCommandBuilder().build(make_request(ArchiveMode.AUDIO, "audio_mp3"), make_config("audio_mp3"))

    expected = "/tmp/ytak/video/%(uploader)s/%(playlist_title)s/%(title)s.%(ext)s"
    assert video_command[video_command.index("-o") + 1] == expected
    assert audio_command[audio_command.index("-o") + 1] == expected


def test_builder_rejects_incompatible_preset():
    """A video request cannot use an audio preset."""
    with pytest.raises(ValueError, match="incompatible"):
        YtDlpCommandBuilder().build(make_request(ArchiveMode.VIDEO, "audio_mp3"), make_config("audio_mp3"))


def test_builder_rejects_request_config_preset_mismatch():
    """A request and configuration must name the same preset."""
    with pytest.raises(ValueError, match="does not match"):
        YtDlpCommandBuilder().build(make_request(), make_config("audio_mp3"))


def test_config_rejects_negative_retry_values():
    """Retry counts cannot be negative."""
    with pytest.raises(ValidationError):
        ArchiveConfig(
            preset="video_720p",
            output_root=Path("/tmp/video"),
            archive_file=Path("/tmp/archive.txt"),
            retry=RetryPolicy.model_validate({"retries": -1}),
        )


def test_config_rejects_non_positive_timeout():
    """A configured timeout must be positive."""
    with pytest.raises(ValidationError):
        ArchiveConfig(
            preset="video_720p",
            output_root=Path("/tmp/video"),
            archive_file=Path("/tmp/archive.txt"),
            timeout_seconds=0,
        )
