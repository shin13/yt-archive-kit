# Path: packages/yt_archive_core/src/yt_archive_core/config.py
# Brief: Validate archive settings at the application boundary.

"""Pydantic models for validated archive configuration."""

from __future__ import annotations

from pathlib import Path
from typing import Literal

from pydantic import BaseModel, ConfigDict, Field, field_validator

PresetName = Literal["video_720p", "audio_mp3"]


class RetryPolicy(BaseModel):
    """Configure yt-dlp retry behavior."""

    model_config = ConfigDict(extra="forbid")

    retries: int = Field(default=5, ge=0)
    fragment_retries: int = Field(default=5, ge=0)
    retry_sleep_seconds: float = Field(default=5.0, ge=0)


class SubtitleConfig(BaseModel):
    """Configure subtitle download and embedding."""

    model_config = ConfigDict(extra="forbid")

    enabled: bool = True
    languages: tuple[str, ...] = ("zh-TW", "en.*")
    format: str = "srt"
    embed: bool = True

    @field_validator("languages")
    @classmethod
    def validate_languages(cls, value: tuple[str, ...]) -> tuple[str, ...]:
        """Reject empty subtitle language patterns."""
        if not value or any(not language.strip() for language in value):
            raise ValueError("languages must contain non-blank values")
        return value


class ArchiveConfig(BaseModel):
    """Validated settings shared by archive adapters."""

    model_config = ConfigDict(extra="forbid")

    preset: PresetName
    output_root: Path
    archive_file: Path
    cookie_file: Path | None = None
    subtitle: SubtitleConfig = Field(default_factory=SubtitleConfig)
    embed_thumbnail: bool = True
    retry: RetryPolicy = Field(default_factory=RetryPolicy)
    timeout_seconds: float | None = Field(default=None, gt=0)
    dry_run: bool = False

    @field_validator("output_root", "archive_file")
    @classmethod
    def validate_paths(cls, value: Path) -> Path:
        """Reject empty path values while preserving relative paths."""
        if not str(value).strip():
            raise ValueError("path must not be blank")
        return value
