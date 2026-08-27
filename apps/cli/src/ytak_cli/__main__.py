# Path: apps/cli/src/ytak_cli/__main__.py
# Brief: Parse ytak commands and render queue and archive history output.

"""Command-line interface for ytak."""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from yt_archive_core.history import HistoryStore, records_as_json, render_markdown
from yt_archive_core.queue import add_urls, load_queue, save_queue


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="ytak", description="Archive video and audio URLs locally.")
    parser.add_argument("--queue-file", type=Path, default=Path("data/queue.json"), help="Path to the local URL queue")
    subparsers = parser.add_subparsers(dest="command", required=True)

    add_parser = subparsers.add_parser("add", help="Add one or more URLs to the queue")
    add_parser.add_argument("urls", nargs="+", help="Video, playlist, or audio URLs")

    subparsers.add_parser("list", help="List queued URLs")
    subparsers.add_parser("clear", help="Clear the queue")

    history_parser = subparsers.add_parser("history", help="Show local archive history")
    history_parser.add_argument("--format", choices=("json", "markdown"), default="markdown")
    history_parser.add_argument("--limit", type=int, help="Show at most the N most recent records")
    return parser


def _history_paths() -> tuple[Path, Path]:
    """Return platform-appropriate history paths.

    Returns:
        A tuple containing the canonical JSONL path and Markdown view path.
    """
    if sys.platform == "darwin":
        data_root = Path.home() / "Library" / "Application Support" / "ytak"
    else:
        data_root = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local" / "share")) / "ytak"
    return data_root / "history.jsonl", data_root / "history.md"


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    if args.command == "add":
        queue = add_urls(args.queue_file, args.urls)
        print(f"Queue: {len(queue)} URL(s)")
        return 0
    if args.command == "list":
        for index, url in enumerate(load_queue(args.queue_file), start=1):
            print(f"{index}. {url}")
        return 0
    if args.command == "clear":
        save_queue(args.queue_file, [])
        print("Queue cleared")
        return 0
    if args.command == "history":
        jsonl_path, markdown_path = _history_paths()
        store = HistoryStore(jsonl_path, markdown_path)
        records = store.read(limit=args.limit)
        if args.format == "json":
            sys.stdout.write(records_as_json(records))
        else:
            sys.stdout.write(render_markdown(records))
        return 0
    return 2


if __name__ == "__main__":
    sys.exit(main())
