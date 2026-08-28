# Path: tests/test_diagnostics.py
# Brief: Verify stable classification of common yt-dlp failures.

from yt_archive_core.infrastructure.diagnostics import classify_failure, is_archive_skipped


def test_detect_archive_skip():
    """The downloader archive message maps to a skipped item."""
    assert is_archive_skipped("[download] has already been recorded in the archive", "")


def test_classify_authentication_failure():
    """Bot checks map to an authentication error code."""
    diagnostic = classify_failure("Sign in to confirm you are not a bot", "", 1)
    assert diagnostic.error_code == "authentication_required"


def test_classify_format_failure():
    """Unavailable formats map to a format error code."""
    diagnostic = classify_failure("ERROR: Requested format is not available", "", 1)
    assert diagnostic.error_code == "format_unavailable"


def test_classify_unknown_failure_keeps_compact_tail():
    """Unknown failures retain only the useful final output lines."""
    diagnostic = classify_failure("one\ntwo\nthree", "", 1)
    assert diagnostic.error_code == "process_failed"
    assert diagnostic.message == "two\nthree"


def test_classify_failure_prefers_stderr_over_progress_stdout():
    """Progress output must not hide the actual downloader error."""
    diagnostic = classify_failure("ERROR: Requested format is not available", "progress\nnoise", 1)

    assert diagnostic.error_code == "format_unavailable"
    assert diagnostic.message == "ERROR: Requested format is not available"
