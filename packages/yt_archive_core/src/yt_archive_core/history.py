# Path: packages/yt_archive_core/src/yt_archive_core/history.py
# Brief: Persist archive attempts as JSONL and render a Markdown history view.

"""Archive history persistence and human-readable rendering."""

from __future__ import annotations

import json
import os
import tempfile
from datetime import UTC, datetime
from pathlib import Path
from typing import Literal
from uuid import UUID, uuid4

from pydantic import BaseModel, ConfigDict, Field, ValidationInfo, field_validator

HISTORY_SCHEMA_VERSION = 1
HistoryFormat = Literal["json", "markdown"]
TerminalStatus = Literal[
    "succeeded",
    "skipped",
    "failed",
    "partial",
    "cancelled",
    "timed_out",
]


class HistoryRecord(BaseModel):
    """A terminal attempt to archive one source item.

    Attributes:
        schema_version: Version of the persisted history record schema.
        job_id: Identifier shared by all items in one archive job.
        item_id: Stable identifier for the source item within the job.
        attempt_id: Unique identifier for this execution attempt.
        recorded_at: Time when the terminal result was persisted.
        url: Original source URL.
        mode: Archive mode used for the attempt.
        preset: Archive preset used for the attempt.
        status: Terminal result status.
        error_code: Optional normalized failure code.
        exit_code: Optional downloader process exit code.
        message: Optional concise, non-sensitive result message.
        output_paths: Paths produced by the attempt.
        started_at: Time when the attempt started.
        finished_at: Time when the attempt reached a terminal state.
    """

    model_config = ConfigDict(extra="forbid")

    schema_version: int = HISTORY_SCHEMA_VERSION
    job_id: UUID
    item_id: UUID
    variant_id: UUID | None = None
    attempt_id: UUID = Field(default_factory=uuid4)
    recorded_at: datetime = Field(default_factory=lambda: datetime.now(UTC))
    url: str
    mode: Literal["video", "audio"]
    preset: str
    status: TerminalStatus
    error_code: str | None = None
    exit_code: int | None = None
    message: str | None = None
    output_paths: list[str] = Field(default_factory=list)
    started_at: datetime
    finished_at: datetime

    @field_validator("url")
    @classmethod
    def validate_url(cls, value: str) -> str:
        """Reject blank source URLs while preserving the original value."""
        if not value.strip():
            raise ValueError("url must not be blank")
        return value

    @field_validator("finished_at")
    @classmethod
    def validate_finished_at(cls, value: datetime, info: ValidationInfo) -> datetime:
        """Ensure a history record finishes no earlier than it starts."""
        started_at = info.data.get("started_at")
        if started_at is not None and value < started_at:
            raise ValueError("finished_at must not be earlier than started_at")
        return value


class HistoryStore:
    """Read and append terminal archive history records.

    JSONL is the canonical source. The Markdown file is rebuilt from JSONL
    after each append and can always be regenerated if materialization fails.
    """

    def __init__(self, jsonl_path: Path, markdown_path: Path | None = None) -> None:
        """Initialize a history store.

        Args:
            jsonl_path: Canonical append-only JSONL path.
            markdown_path: Optional materialized Markdown path.
        """
        self.jsonl_path = jsonl_path
        self.markdown_path = markdown_path or jsonl_path.with_suffix(".md")

    def append(self, record: HistoryRecord) -> None:
        """Append a record and refresh the Markdown materialized view.

        Args:
            record: Terminal archive attempt to persist.

        Raises:
            OSError: If either history file cannot be written.
            ValueError: If the existing JSONL contains an invalid record.
        """
        self.append_many([record])

    def append_many(self, records: list[HistoryRecord]) -> None:
        """Append records in one durable write and refresh Markdown once.

        Args:
            records: Terminal archive attempts to persist in order.

        Raises:
            OSError: If either history file cannot be written.
            ValueError: If the existing JSONL contains an invalid record.
        """
        if not records:
            return
        self.jsonl_path.parent.mkdir(parents=True, exist_ok=True)
        with self.jsonl_path.open("a", encoding="utf-8") as file:
            file.writelines(record.model_dump_json() + "\n" for record in records)
            file.flush()
            os.fsync(file.fileno())
        self.materialize_markdown()

    def read(self, limit: int | None = None) -> list[HistoryRecord]:
        """Read validated records in persisted order.

        Args:
            limit: Optional maximum number of most recent records to return.

        Returns:
            History records, ordered from oldest to newest when no limit is set.

        Raises:
            OSError: If the canonical history file cannot be read.
            ValueError: If a line is not valid JSON or does not match the schema.
        """
        if limit is not None and limit < 0:
            raise ValueError("limit must not be negative")
        if not self.jsonl_path.exists():
            return []
        records: list[HistoryRecord] = []
        for line_number, line in enumerate(self.jsonl_path.read_text(encoding="utf-8").splitlines(), 1):
            if not line.strip():
                continue
            try:
                records.append(HistoryRecord.model_validate_json(line))
            except ValueError as error:
                raise ValueError(f"Invalid history record at line {line_number}: {self.jsonl_path}") from error
        if limit is not None:
            if limit < 0:
                raise ValueError("limit must not be negative")
            return records[-limit:] if limit else []
        return records

    def materialize_markdown(self) -> None:
        """Rebuild Markdown atomically from the canonical JSONL records."""
        content = render_markdown(self.read())
        self.markdown_path.parent.mkdir(parents=True, exist_ok=True)
        file_descriptor, temporary_name = tempfile.mkstemp(
            prefix=f".{self.markdown_path.name}.",
            dir=self.markdown_path.parent,
            text=True,
        )
        try:
            with os.fdopen(file_descriptor, "w", encoding="utf-8") as file:
                file.write(content)
                file.flush()
                os.fsync(file.fileno())
            os.replace(temporary_name, self.markdown_path)
        except Exception:
            Path(temporary_name).unlink(missing_ok=True)
            raise


def render_markdown(records: list[HistoryRecord]) -> str:
    """Render archive history records as concise Markdown.

    Args:
        records: Records to render in display order.

    Returns:
        Markdown document ending with a newline.
    """
    lines = ["# Archive History", ""]
    if not records:
        lines.append("No archive history.")
        return "\n".join(lines) + "\n"

    for record in reversed(records):
        lines.extend(
            [
                f"## {record.finished_at.isoformat()} — {record.status}",
                "",
                f"- Job: `{record.job_id}`",
                f"- Item: `{record.item_id}`",
                f"- Attempt: `{record.attempt_id}`",
                f"- Mode: `{record.mode}`",
                f"- Preset: `{record.preset}`",
                f"- URL: `{record.url}`",
            ]
        )
        if record.output_paths:
            lines.append(f"- Output: {', '.join(f'`{path}`' for path in record.output_paths)}")
        if record.error_code:
            lines.append(f"- Error: `{record.error_code}`")
        if record.message:
            lines.append(f"- Message: {record.message}")
        lines.append("")
    return "\n".join(lines)


def records_as_json(records: list[HistoryRecord]) -> str:
    """Serialize history records as a JSON array for CLI output.

    Args:
        records: Records to serialize.

    Returns:
        Indented JSON array ending with a newline.
    """
    return json.dumps([record.model_dump(mode="json") for record in records], ensure_ascii=False, indent=2) + "\n"
