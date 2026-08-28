# YT Archive Kit

YT Archive Kit 是一個基於 [yt-dlp](https://github.com/yt-dlp/yt-dlp) 開發的個人專案，也是一個簡單的小工具：貼上一個影片連結或 playlist，就能備份成影片或 MP3。CLI 指令是 `ytak`。

[![CI](https://github.com/shin13/yt-archive-kit/actions/workflows/ci.yml/badge.svg)](https://github.com/shin13/yt-archive-kit/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

## 繁體中文

### 快速試用

需要 Python 3.11+、[uv](https://docs.astral.sh/uv/) 與 `ffmpeg`。

從 GitHub 下載並試用：

```bash
git clone https://github.com/shin13/yt-archive-kit.git
cd yt-archive-kit
uv sync
uv run --package ytak-cli ytak add "https://www.youtube.com/watch?v=jNQXAC9IVRw"
uv run --package ytak-cli ytak archive --preset audio_mp3 --dry-run
```

`--dry-run` 只預覽，不會下載。確認沒問題後，拿掉 `--dry-run` 就會真的保存成 MP3：

```bash
uv run --package ytak-cli ytak archive --preset audio_mp3
```

想保存成影片，改用：

```bash
uv run --package ytak-cli ytak archive --preset video_720p
```

套件發布後，使用者可直接安裝：

```bash
uv tool install ytak-cli
ytak --help
```

也可以保存整個 playlist：

```bash
ytak add "https://www.youtube.com/playlist?list=PLJV_el3uVTsMOzDAUQ0cj9oLqEnqTSBkl"
ytak archive --preset audio_mp3
```

### 常用指令

```bash
ytak list
ytak archive --preset video_720p
ytak archive --preset audio_mp3
ytak history
ytak paths
ytak clear
```

- `video_720p`：保存最高 720p 以內的影片。
- `audio_mp3`：保存為 MP3。
- `--dry-run`：只預覽，不下載。
- `ytak paths`：查看 queue、影片、音訊與 history 的實際位置。
- `ytak clear`：只清空待處理網址，不刪除已保存的媒體。

### 檔案放在哪裡？

macOS 預設位置：

```text
~/Library/Application Support/ytak/archives/video/
~/Library/Application Support/ytak/archives/audio/
~/Library/Application Support/ytak/history.jsonl
~/Library/Application Support/ytak/history.md
```

想放到其他磁碟：

```bash
YTAK_DATA_HOME=/Volumes/MyDisk/ytak ytak paths
```

### 安全與限制

只保存你擁有、屬於公有領域，或得到明確授權可以下載的內容。不要用於破解 DRM 或繞過存取控制。cookies、私人網址、queue、history 與下載檔案都不應加入 Git。

整合測試需要真的連線與下載，因此預設不執行：

```bash
YTAK_RUN_INTEGRATION=1 uv run pytest -m integration
```

## English

YT Archive Kit is a personal project built on [yt-dlp](https://github.com/yt-dlp/yt-dlp). It is a small tool: give it a video link or a playlist, and it saves the content as video or MP3. The CLI command is `ytak`.

### Quick try

Requirements: Python 3.11+, [uv](https://docs.astral.sh/uv/), and `ffmpeg`.

Clone the repo and try it:

```bash
git clone https://github.com/shin13/yt-archive-kit.git
cd yt-archive-kit
uv sync
uv run --package ytak-cli ytak add "https://www.youtube.com/watch?v=jNQXAC9IVRw"
uv run --package ytak-cli ytak archive --preset audio_mp3 --dry-run
```

`--dry-run` previews the job without downloading. Remove it to save the MP3:

```bash
uv run --package ytak-cli ytak archive --preset audio_mp3
```

To save a video instead:

```bash
uv run --package ytak-cli ytak archive --preset video_720p
```

After the package is published:

```bash
uv tool install ytak-cli
ytak --help
```

You can also save a playlist:

```bash
ytak add "https://www.youtube.com/playlist?list=PLJV_el3uVTsMOzDAUQ0cj9oLqEnqTSBkl"
ytak archive --preset audio_mp3
```

Common commands:

```bash
ytak list
ytak archive --preset video_720p
ytak archive --preset audio_mp3
ytak history
ytak paths
ytak clear
```

`ytak paths` shows the queue, media, archive-index, and history locations. `ytak clear` clears only the pending URL queue.

On macOS, data is stored under `~/Library/Application Support/ytak/`. Set `YTAK_DATA_HOME` to move it to another disk.

Only archive content you own, public-domain content, or content you are allowed to download. Do not bypass DRM or access controls. Keep cookies and local runtime data out of Git.

## Development

```bash
uv sync
uv run pytest
uv run ruff check .
uv run ruff format --check .
```

## License and thanks

MIT. See [LICENSE](LICENSE) and [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md) for the open-source projects and contributors that make this project possible.
