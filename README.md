# YT Archive Kit

`ytak` is a local-first toolkit for preserving video and audio that you want to keep. It is designed around repeatable archives rather than one-off downloads.

## 繁體中文簡介

`ytak` 是一個把影片或音訊保存到自己電腦的工具。它適合保存自己擁有、公開領域，或明確得到授權可以下載的內容。它不是用來破解 DRM 或繞過網站的登入與存取限制。

簡單說，使用方式是：先把網址放進清單，再選擇要保存影片或 MP3，最後執行 archive。下次再執行同一個網址時，工具會辨認已經保存過的項目，不會把同一份內容重複下載。

## Current status

The core and CLI currently support:

- ordered URL queue with versioned persistence and legacy-list migration
- `video_720p` and `audio_mp3` presets
- dry-run, timeout, archive skip detection, and output validation
- structured per-item results and JSONL/Markdown history
- playlist item observations, declared item counts, and partial-job detection
- subprocess timeout and cancellation handling with process-group termination

Playlist start／completion events correlate failed items with URL and index when yt-dlp emits `before_dl` events. Pure process-level errors without item events remain unattributed.
MCP and macOS adapters remain deferred until the core contract is stable.

## Development

Requirements: Python 3.11+ and [uv](https://docs.astral.sh/uv/).

After installing the package, use the CLI directly:

```bash
uv tool install ytak-cli
ytak --help
```

```bash
uv sync
uv run pytest
uv run ruff check .
uv run --package ytak-cli ytak --help
```

## Queue commands

```bash
ytak add "https://www.youtube.com/watch?v=..."
ytak list
ytak clear
```

## Archive commands

```bash
ytak archive --preset video_720p --dry-run
ytak archive --preset audio_mp3
ytak archive --preset video_720p --timeout 300
ytak archive --preset video_720p --output /path/to/output
ytak archive --preset video_720p --cookie-file /path/to/cookies.txt
```

例如，加入一個 playlist：

```bash
ytak add "https://www.youtube.com/playlist?list=PLJV_el3uVTsMOzDAUQ0cj9oLqEnqTSBkl"
ytak archive --preset audio_mp3
```

`yt-dlp` is installed with the CLI. `ffmpeg` must also be available on `PATH` for video muxing and MP3 conversion; `ytak` checks this before starting a real archive.

## History

```bash
ytak history
ytak history --format json
ytak history --limit 20
```

History is stored in the platform user data directory as canonical append-only JSONL plus a Markdown view. Set `YTAK_DATA_HOME` to relocate history and default archives (for example, to an external volume). Queue data defaults to `data/queue.json` and is ignored by Git.

### History record rotation / cap（歷史紀錄上限）

每次 archive 後，`ytak` 會留下紀錄，例如網址、成功或跳過、錯誤原因和輸出檔案位置。這些紀錄目前會一直累積，像是在筆記本最後面不停加新頁。

「rotation」是定期把很舊的紀錄移到另一個檔案；「cap」是設定最多只保留幾筆，例如只保留最近 10,000 筆。這樣可以避免歷史檔案越來越大，讓每次 archive 都越來越慢，也避免佔用太多磁碟空間。

目前版本還沒有自動 rotation/cap；現在的 JSONL 是完整的 append-only 紀錄。這是下一個 release hardening 項目，設計時必須先保留原始資料備份，避免清理歷史時誤刪使用者需要的紀錄。

如果忘記檔案放在哪裡，可以直接查看：

```bash
ytak paths
```

### CLI real-download acceptance run（真實下載驗收）

單元測試像是在教室裡用假的小道具測試；real-download acceptance run 則是在安全的暫存資料夾中，真的叫 yt-dlp 下載一個公開短片，確認整條流程都能工作。它會檢查：

1. 影片真的產生檔案，而且檔案不是空的。
2. MP3 模式真的產生 `.mp3`。
3. 再跑一次時，工具顯示 `skipped`，不重複下載，且 exit code 是 0。
4. playlist 中已保存的項目不會被誤報成失敗。

這種測試需要網路，也可能受 YouTube 臨時變更影響，所以平常的 PR 測試不會自動執行。明確同意要做外部服務測試時，可使用：

```bash
YTAK_RUN_INTEGRATION=1 uv run pytest -m integration
```

測試會使用隔離的暫存目錄，不應使用個人 cookies；不要把下載出的媒體、queue 或 history 檔案加入 Git。若要指定其他影片或 playlist，可設定 `YTAK_INTEGRATION_VIDEO_URL`、`YTAK_INTEGRATION_AUDIO_URL` 或 `YTAK_INTEGRATION_PLAYLIST_URL`。

## Safety

Only archive content that you own, that is in the public domain, or that you have permission to download. The project does not bypass DRM or access controls. Cookies and other credentials must remain local and must never be committed.

## Planned interfaces

- Python core and CLI (`ytak`) for batch archiving
- Native macOS app using the same core contract
- Optional MCP adapter for agent-controlled, local downloads

## License

MIT; see [LICENSE](LICENSE). Open-source dependencies are acknowledged in [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md).
