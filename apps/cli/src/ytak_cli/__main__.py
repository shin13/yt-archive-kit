# Path: apps/cli/src/ytak_cli/__main__.py
# Brief: Parse ytak commands and render queue and archive history output.

"""Command-line interface for ytak."""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from yt_archive_core.application import ArchiveHistoryError, ArchiveService
from yt_archive_core.config import ArchiveConfig, PresetName
from yt_archive_core.domain import ArchiveJobResult, ArchiveMode, ArchiveRequest
from yt_archive_core.history import HistoryStore, records_as_json, render_markdown
from yt_archive_core.infrastructure.downloader import YtDlpDownloader
from yt_archive_core.queue import add_urls, load_queue, save_queue


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="ytak", description="Archive video and audio URLs locally.")
    parser.add_argument(
        "--queue-file", type=Path, default=_data_root() / "queue.json", help="Path to the local URL queue"
    )
    subparsers = parser.add_subparsers(dest="command", required=True)

    add_parser = subparsers.add_parser("add", help="Add one or more URLs to the queue")
    add_parser.add_argument("urls", nargs="+", help="Video, playlist, or audio URLs")

    subparsers.add_parser("list", help="List queued URLs")
    subparsers.add_parser("clear", help="Clear the queue")
    subparsers.add_parser("paths", help="Show queue, archive, and history locations")

    archive_parser = subparsers.add_parser("archive", help="Archive queued URLs")
    archive_parser.add_argument("--preset", choices=("video_720p", "audio_mp3"), required=True)
    archive_parser.add_argument("--dry-run", action="store_true", help="Preview without starting downloads")
    archive_parser.add_argument("--timeout", type=float, help="Maximum seconds per item")
    archive_parser.add_argument("--output", type=Path, help="Override the output directory")
    archive_parser.add_argument("--cookie-file", type=Path, help="Optional external Netscape cookie file")

    history_parser = subparsers.add_parser("history", help="Show local archive history")
    history_parser.add_argument("--format", choices=("json", "markdown"), default="markdown")
    history_parser.add_argument("--limit", type=int, help="Show at most the N most recent records")
    return parser


def _data_root() -> Path:
    """Return the fixed local directory for queue, history, and archive indexes."""
    override = os.environ.get("YTAK_DATA_HOME")
    if override:
        return Path(override).expanduser()
    if sys.platform == "darwin":
        return Path.home() / ".ytak"
    return Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share")) / "ytak"


def _media_root() -> Path:
    """Return the default root for downloaded media, separate from ytak metadata."""
    override = os.environ.get("YTAK_MEDIA_HOME")
    if override:
        return Path(override).expanduser()
    if sys.platform == "darwin":
        return Path.home() / "Videos" / "ytak"
    return Path.home() / "Videos" / "ytak"


def _history_paths() -> tuple[Path, Path]:
    """Return platform-appropriate history paths.

    Returns:
        A tuple containing the canonical JSONL path and Markdown view path.
    """
    data_root = _data_root()
    return data_root / "history.jsonl", data_root / "history.md"


def _archive_config(
    preset: PresetName, output: Path | None, cookie_file: Path | None, timeout: float | None, dry_run: bool
) -> ArchiveConfig:
    """Build archive configuration from validated CLI options."""
    mode_name = "video" if preset == "video_720p" else "audio"
    output_root = output or _media_root() / mode_name
    return ArchiveConfig(
        preset=preset,
        output_root=output_root,
        archive_file=_data_root() / "archives" / f"{mode_name}.txt",
        cookie_file=cookie_file,
        timeout_seconds=timeout,
        dry_run=dry_run,
    )


def _print_archive_summary(result: ArchiveJobResult) -> None:
    """Render a concise archive job summary."""
    for index, item in enumerate(result.items, start=1):
        print(f"[{index}/{len(result.items)}] {item.status.value}: {item.url}")
        if item.message:
            print(f"  {item.message}")
    print(f"Summary: {result.status.value}; {len(result.items)} item(s)")


def _print_paths(queue_file: Path) -> None:
    """Print the concrete local paths used by the CLI."""
    data_root = _data_root()
    history_jsonl, history_markdown = _history_paths()
    print(f"data_root: {data_root}")
    print(f"queue: {queue_file.expanduser().resolve()}")
    media_root = _media_root()
    print(f"video_archive: {media_root / 'video'}")
    print(f"audio_archive: {media_root / 'audio'}")
    print(f"video_archive_index: {data_root / 'archives' / 'video.txt'}")
    print(f"audio_archive_index: {data_root / 'archives' / 'audio.txt'}")
    print(f"history_jsonl: {history_jsonl}")
    print(f"history_markdown: {history_markdown}")


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.command == "add":
        try:
            queue = add_urls(args.queue_file, args.urls)
        except (OSError, ValueError) as error:
            print(f"Error: {error}", file=sys.stderr)
            return 2
        print(f"Queue: {len(queue)} URL(s)")
        return 0
    if args.command == "list":
        try:
            queue = load_queue(args.queue_file)
        except (OSError, ValueError) as error:
            print(f"Error: {error}", file=sys.stderr)
            return 2
        for index, url in enumerate(queue, start=1):
            print(f"{index}. {url}")
        return 0
    if args.command == "clear":
        try:
            save_queue(args.queue_file, [])
        except OSError as error:
            print(f"Error: {error}", file=sys.stderr)
            return 2
        print("Queue cleared")
        return 0
    if args.command == "paths":
        _print_paths(args.queue_file)
        return 0
    if args.command == "archive":
        preset: PresetName = args.preset
        mode = ArchiveMode.VIDEO if preset == "video_720p" else ArchiveMode.AUDIO
        try:
            config = _archive_config(preset, args.output, args.cookie_file, args.timeout, args.dry_run)
            requests = []
            for index, url in enumerate(load_queue(args.queue_file), start=1):
                try:
                    requests.append(ArchiveRequest(url, mode, preset))
                except ValueError as error:
                    raise ValueError(f"queue item {index} is invalid: {error}") from error
            jsonl_path, markdown_path = _history_paths()
            result = ArchiveService(YtDlpDownloader(), HistoryStore(jsonl_path, markdown_path)).run(requests, config)
        except ArchiveHistoryError as error:
            _print_archive_summary(error.partial_result)
            print(f"Error: history persistence failed: {error}", file=sys.stderr)
            return 2
        except (OSError, ValueError) as error:
            print(f"Error: {error}", file=sys.stderr)
            return 2
        except KeyboardInterrupt:
            print("Error: archive cancelled by user", file=sys.stderr)
            return 130
        _print_archive_summary(result)
        return result.exit_code
    if args.command == "history":
        jsonl_path, markdown_path = _history_paths()
        store = HistoryStore(jsonl_path, markdown_path)
        try:
            records = store.read(limit=args.limit)
        except (OSError, ValueError) as error:
            print(f"Error: {error}", file=sys.stderr)
            return 2
        if args.format == "json":
            sys.stdout.write(records_as_json(records))
        else:
            sys.stdout.write(render_markdown(records))
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main())
