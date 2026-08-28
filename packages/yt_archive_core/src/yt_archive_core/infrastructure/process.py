# Path: packages/yt_archive_core/src/yt_archive_core/infrastructure/process.py
# Brief: Execute external commands with captured output and controllable lifecycle.

"""Subprocess implementation of the process runner port."""

from __future__ import annotations

import os
import signal
import subprocess
from pathlib import Path

from yt_archive_core.ports import ProcessCancelledError, ProcessResult, ProcessTimeoutError


class SubprocessRunner:
    """Run external commands through a controllable subprocess lifecycle."""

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
            ProcessCancelledError: If the process is interrupted by the user.
        """
        process = subprocess.Popen(
            command,
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            cwd=cwd,
            text=True,
            start_new_session=True,
        )
        try:
            stdout, stderr = process.communicate(timeout=timeout_seconds)
        except subprocess.TimeoutExpired as error:
            _stop_process(process)
            raise ProcessTimeoutError(f"process timed out after {timeout_seconds} seconds") from error
        except KeyboardInterrupt as error:
            _stop_process(process)
            raise ProcessCancelledError("process cancelled by user") from error
        return ProcessResult(process.returncode, stdout, stderr)


def _stop_process(process: subprocess.Popen[str]) -> None:
    """Terminate a process group and escalate to kill if needed."""
    try:
        if process.poll() is None:
            if os.name == "posix":
                os.killpg(process.pid, signal.SIGTERM)
            else:
                process.terminate()
            try:
                process.wait(timeout=2)
            except subprocess.TimeoutExpired:
                if os.name == "posix":
                    os.killpg(process.pid, signal.SIGKILL)
                else:
                    process.kill()
                process.wait()
    finally:
        process.communicate()
