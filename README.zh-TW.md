# YTK

[English](README.md) | **繁體中文**

原生 macOS 桌面工具，免環境設定即可下載與歸檔 YouTube 影片、Shorts、播放清單與 MP3 音訊。

<p align="center">
  <img src="docs/images/queue-zh-tw.png" alt="YTK 下載佇列主畫面" width="840">
</p>

## 安裝與更新（macOS 14+，Apple Silicon）

**方式一：Homebrew（方便日後一鍵升級）**

```bash
brew install --cask --no-quarantine shin13/tap/ytk
# 日後升級：
brew update && brew upgrade --cask ytk
```

**方式二：直接下載**

1. 前往 [GitHub Releases](https://github.com/shin13/yt-archive-kit/releases) 下載最新 `YTK-vX.Y.Z-macos-arm64.zip`。
2. 解壓縮並將 `YTK.app` 拖入 `/Applications`（更新時直接覆蓋取代舊版即可）。
3. 首次開啟前於終端機執行一次解除隔離（釋出版本採 ad-hoc 簽章）：

```bash
xattr -dr com.apple.quarantine /Applications/YTK.app
```

*或先雙擊開啟一次，再至「**系統設定 → 隱私權與安全性 → 仍要打開**」。*

設定、佇列、歷史紀錄與 YouTube 登入工作階段皆存於 `~/Library/Application Support/YTK/`，更新時會自動完整保留。

## 重點功能

- **開箱即用**：`YTK.app` 內建 `yt-dlp`、`QuickJS-NG` 與 `ffmpeg`/`ffprobe`，不需安裝 Homebrew 或 Python。
- **單項多格式勾選**：每條連結可自由複選 `720p`、`1080p`、`MP3`，直式 Shorts 亦能維持完整解析度。
- **內建 YouTube 搜尋**：免 API Key 直接在 App 內搜尋 YouTube，一鍵加入下載佇列或追蹤創作者頻道。
- **頻道／播放清單追蹤清單（Watchlist）**：集中管理常看頻道與播放清單，手動檢查更新並增量加入新影片（預設每次最多 `5` 支），支援「標記舊片已歸檔」，不做背景輪詢。
- **即開即播的輸出格式**：影片輸出 QuickTime 相容 `.mp4`（支援自動字幕補抓、內嵌或保留 `.srt`，以及選配 `.description`/`.info.json`/`.jpg` 封面封存），音訊輸出 `.mp3`（可選 `VBR` / `320k`–`128k` 與封面），檔名自動標註 `[1080p]` / `[VBR]` 避免覆蓋。
- **內建 YouTube 登入（選用）**：隔離 WebView 登入（`設定 → 驗證`），免開鑰匙圈或完全磁碟取用權限，並支援帳號保護降速模式。
- **內建更新檢查**：於 `設定 → 更新` 檢查新版 `YTK.app`，並支援一鍵 SHA-256 驗證更新或還原 `yt-dlp`。
- **原生 macOS 體驗**：即時切換繁體中文 / English、淺色 / 深色 / 跟隨系統外觀、可搜尋歷史紀錄與完整背景行程清理。

<p align="center">
  <img src="docs/images/settings-zh-tw.png" alt="YTK 格式與字幕設定畫面" width="520">
</p>

## 預設檔案位置

| 類型 | 路徑 |
| --- | --- |
| 影片 | `~/Movies/YTK/<頻道>/<標題> [1080p].mp4` |
| 音訊 | `~/Music/YTK/<頻道>/<標題> [VBR].mp3` |
| 應用程式資料 | `~/Library/Application Support/YTK/` |

## 從原始碼建置

```bash
./scripts/fetch-binaries.sh          # 下載內建 yt-dlp、qjs、ffmpeg
swift test                           # 執行離線單元測試
./scripts/bundle-app.sh --install --run
```

## 使用範圍與授權

僅供歸檔您擁有版權或獲授權下載的內容；YTK 不會繞過任何 DRM 保護。  
採用 MIT 授權，詳見 [LICENSE](LICENSE) 與 [ACKNOWLEDGMENTS.md](ACKNOWLEDGMENTS.md)。
