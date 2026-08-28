# Path: packages/yt_archive_core/src/yt_archive_core/infrastructure/diagnostics.py
# Brief: Classify common yt-dlp failures into stable error codes.

"""Small, deterministic yt-dlp diagnostic classifier."""

from __future__ import annotations

from dataclasses import dataclass


@dataclass(frozen=True, slots=True)
class Diagnostic:
    """A normalized downloader diagnostic."""

    error_code: str
    message: str


def is_archive_skipped(stdout: str, stderr: str) -> bool:
    """Return whether yt-dlp reports an archive skip."""
    output = f"{stdout}\n{stderr}".lower()
    return "has already been recorded in the archive" in output


def classify_failure(stderr: str, stdout: str, returncode: int) -> Diagnostic:
    """Classify process output into a stable error code.

    Args:
        stderr: Captured standard error.
        stdout: Captured standard output.
        returncode: Process return code.

    Returns:
        Normalized diagnostic with a concise message.
    """
    output = f"{stderr}\n{stdout}"
    stderr_lines = [line.strip() for line in stderr.splitlines() if line.strip()]
    output_lines = [line.strip() for line in output.splitlines() if line.strip()]
    error_lines = [line for line in stderr_lines if line.startswith(("ERROR:", "WARNING:"))]
    message_lines = error_lines[-2:] or stderr_lines[-2:] or output_lines[-2:]
    lines = message_lines
    message = "\n".join(lines[-2:]) or f"exit code {returncode}"
    if "Sign in to confirm" in output or "cookies are no longer valid" in output:
        return Diagnostic("authentication_required", message)
    if "Requested format is not available" in output:
        return Diagnostic("format_unavailable", message)
    return Diagnostic("process_failed", message)
