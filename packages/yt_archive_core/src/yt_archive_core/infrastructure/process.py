# Path: packages/yt_archive_core/src/yt_archive_core/infrastructure/process.py
# Brief: Execute external commands with captured output and timeout handling.

"""Subprocess implementation of the process runner port."""

from __future__ import annotations

import subprocess
from pathlib import Path

from yt_archive_core.ports import ProcessCancelledError, ProcessResult, ProcessTimeoutError


class SubprocessRunner:
    """Run external commands through Python's subprocess API."""

    def run(self, command: list[str], timeout_seconds: float | None = None, cwd: Path | None = None) -> ProcessResult:
        """Run a command without invoking a shell.

        Args:
            command: Executable and arguments.
            timeout_seconds: Optional timeout for the child process.
            cwd: Optional process working directory.

        Returns:
            Captured stdout, stderr, and return code.

        Raises:
            FileNotFoundError: If the executable is unavailable.
            ProcessTimeoutError: If the process exceeds the timeout.
        """
        try:
            completed = subprocess.run(
                command,
                capture_output=True,
                check=False,
                cwd=cwd,
                text=True,
                timeout=timeout_seconds,
            )
        except subprocess.TimeoutExpired as error:
            raise ProcessTimeoutError(f"process timed out after {timeout_seconds} seconds") from error
        except KeyboardInterrupt as error:
            raise ProcessCancelledError("process cancelled by user") from error
        return ProcessResult(completed.returncode, completed.stdout, completed.stderr)
