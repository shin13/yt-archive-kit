# YT Archive Kit 開發規格

## 目標

將既有 downloader 的下載能力重建為可測試、可重複執行、local-first 的 `ytak` 工具。

核心原則：

- Core 優先；CLI、MCP、macOS 都是 adapter。
- 使用者明確指定下載行為；不繞過 DRM 或 access control。
- 每個 URL 都產生可追蹤的結構化結果。
- runtime data、credentials、下載內容永不進入 source control。
- 優先簡單、清楚、可測試的 deep module；避免過早抽象。

## 開發標準

### 工具鏈

- 使用 Python `>=3.11`。
- 使用 uv 管理 workspace、依賴、lockfile 與執行環境。
- 標準驗證命令：

```bash
uv sync
uv run pytest
uv run ruff check .
```

- 新增或移除依賴使用 `uv add` / `uv remove`，不可手動修改 lockfile。
- 不直接修改 legacy repo。

### 程式碼風格

- 所有 public function、class、method 都使用完整 type hints。
- 使用 Pydantic v2 建立外部輸入、設定與可序列化結果模型。
- 使用 Google style docstring。
- 每個 Python、Shell、Swift 或其他可執行 script 的檔案開頭加入：

```text
# Path: 相對於 repo root 的路徑
# Brief: 一句話說明用途
```

- 新增 Python module 時，header 必須位於 module docstring 前。
- Comment 只解釋「為什麼」；不重述明顯程式碼。
- 函式保持單一責任；避免超過一個主要抽象層。
- 避免 global mutable state、隱藏 filesystem side effect 與直接 `print()` 於 core。
- CLI 才負責格式化輸出；core 使用 return value、domain event 或 logger。
- 命名使用清楚的 domain vocabulary，不使用含義不明的縮寫。
- 不為了形式上的 Clean Architecture 建立空 wrapper、無行為 interface 或過深目錄。

## 架構

採用可調整的 Clean Architecture 變體，依賴方向由外向內：

```text
apps/cli       ─┐
apps/mcp        ├─> application / core contract ─> domain
apps/macos     ─┘              │
                               └─> ports
                                    └─> infrastructure adapters
```

### Domain

位置：`packages/yt_archive_core/src/yt_archive_core/domain/`

負責穩定的業務概念，不依賴 argparse、subprocess、yt-dlp、Pydantic I/O 細節或 UI。

最低限度模型：

- `ArchiveMode`: `video`、`audio`
- `ArchiveStatus`: `pending`、`running`、`succeeded`、`skipped`、`failed`、`partial`、`cancelled`、`timed_out`、`empty`
- `ArchiveRequest`
- `ArchiveItemResult`
- `ArchiveJobResult`
- `ArchiveError`

Domain model 的 invariant：

- URL 不可為空白字串。
- 一個 item 只對應一個明確 mode 與 preset。
- `succeeded` 必須有成功依據；不可只因沒有 exception 就判定成功。
- job 可以是 `partial`，不能用單一 process exit code 掩蓋 item-level failure。

### Application

位置：`packages/yt_archive_core/src/yt_archive_core/application/`

負責 use case 與流程協調：

- `ArchiveService`
- `QueueService`
- `InspectUrl`
- `RunArchiveJob`
- `PreviewArchiveJob`

Application layer 應依賴 ports，不直接建立 subprocess 或讀取 CLI arguments。

目前已建立的 inspection contract：

- `InspectUrl`：驗證並 inspect 單一 HTTP(S) URL。
- `MetadataInspectorPort`：由 infrastructure adapter 提供 metadata。
- `InspectionResult`：成功時必須包含 metadata；失敗時保留 stable error code/message，且不可產生假 metadata。
- inspection 不寫入 download history。

macOS queue item 的多輸出選擇以 `ArchiveItemPlan` 與 `ArchiveVariant` 表達。每個 variant 有獨立
identity、`ArchiveMode` 與 preset；空 variants 或重複 variants 都必須拒絕。現有單一
`ArchiveRequest` executor 暫時保留相容性，parent/child fan-out 尚待下一階段實作。

### Ports

位置：`packages/yt_archive_core/src/yt_archive_core/ports/`

只定義 core 需要的能力，例如：

- `DownloaderPort`
- `ArchiveStorePort`
- `ProcessRunnerPort`
- `ClockPort`
- `LoggerPort`（只有在確有需要時建立）

Port 必須小而穩定。若只有一個實作且沒有測試替換價值，不要為了架構形式增加 interface。

### Infrastructure

位置：`packages/yt_archive_core/src/yt_archive_core/infrastructure/`

負責外部世界：

- `YtDlpDownloader`
- subprocess 執行器
- JSON queue store
- download archive store
- filesystem output validator
- logging adapter

Infrastructure 可以依賴 yt-dlp、Pydantic serialization、subprocess 與 filesystem；domain 不可以反向依賴它。

### CLI adapter

位置：`apps/cli/src/ytak_cli/`

負責：

- argparse command parsing
- Pydantic input validation error rendering
- progress/result presentation
- process exit code mapping
- user-facing concise messages

CLI 不負責：

- 建構 yt-dlp command
- 實作 download/retry/archive 邏輯
- 直接操作 queue JSON schema
- 直接處理 credentials 內容

## 設定與資料模型

使用 Pydantic v2 建立設定模型。外部輸入先 validation，再轉成 application/domain 可用的 immutable-like request。

最低限度設定：

```text
ArchiveConfig
├── output_root
├── preset
├── subtitle
│   ├── enabled
│   ├── languages
│   └── format
├── thumbnail
├── metadata
├── credentials
│   └── cookie_file: optional external path
├── archive_file
├── retry_policy
│   ├── retries
│   ├── fragment_retries
│   └── retry_sleep_seconds
├── timeout_seconds
└── dry_run
```

規則：

- 預設 output path 必須跨平台；不得硬編碼使用者本機路徑。
- cookie path 必須是外部 runtime path，且不得將 cookie 內容載入 log 或結果。
- 設定模型要拒絕不合理值，例如負數 timeout、空 preset、空 output root。
- Schema 變更需同步更新測試與簡短文件；不要保留未說明的隱式相容行為。

## 下載 preset

第一階段實作：

### `video_720p`

- 優先選擇 720p 以下最佳格式，無法取得時使用 fallback。
- 支援單片與 playlist。
- 可設定字幕語言，預設 `zh-TW`、`en.*`。
- 可選擇字幕轉換、嵌入字幕與嵌入縮圖。
- 使用獨立 download archive。

### `audio_mp3`

- 使用最佳音訊來源。
- 轉換為 MP3。
- 預設最高音訊品質。
- 使用獨立 download archive。

Preset 只描述意圖與設定；yt-dlp argument mapping 集中在 infrastructure adapter，避免 CLI 與 core application 散落 command flags。

## 下載結果契約

`ArchiveItemResult` 至少包含：

- `url`
- `mode`
- `preset`
- `status`
- `exit_code: int | None`
- `error_code: str | None`
- `message: str | None`
- `output_paths`
- `started_at`
- `finished_at`
- `playlist_item_count: int | None`

建議 error code：

```text
invalid_request
downloader_not_found
ffmpeg_not_found
credentials_missing
authentication_required
format_unavailable
timeout
cancelled
process_failed
output_validation_failed
partial_playlist_failure
unknown
```

`ArchiveJobResult` 必須提供：

- job-level status
- item results
- counts by status
- 是否存在 failure
- 可供 CLI 轉換的 exit code

狀態規則：

- 全部成功才是 `succeeded`。
- 有成功也有失敗是 `partial`。
- 沒有 item 不可偽裝成成功下載；應明確回報 empty/no-op。
- archive skip 必須是 `skipped`，不是 `succeeded`。

## Queue 與 runtime data

- Queue 預設位於 ignored runtime data 目錄。
- Queue schema 必須版本化，至少保留 `schema_version`。
- missing queue 可視為空 queue。
- 空白檔、malformed JSON、錯誤 schema 必須產生清楚且可操作的錯誤。
- URL 去重保留輸入順序。
- 個人 URL、cookies、log、download archive 與下載媒體不得進入 Git。

## Download / archive history

系統必須保存使用者的下載與 archive 歷史，提供 machine-readable 與 human-readable 兩種格式。

### Storage

- 歷史資料位於固定的 local metadata directory，不位於 repository source tree；macOS 預設為 `~/.ytak/`。
- machine-readable history 使用 append-only JSONL；每行代表一個已結束的 item attempt。
- human-readable history 使用 Markdown，由相同的 structured result 產生。
- 兩種格式都必須記錄同一個 `job_id` 與 `item_id`，不可各自產生不一致的 identifier。
- 寫入 terminal item result 後才更新 history；`succeeded`、`skipped`、`failed`、`partial`、`cancelled` 與 `timed_out` 都必須記錄，`pending` 與 `running` 不得寫成終態紀錄。
- history 寫入失敗必須回報為 operational error，不得覆蓋原始下載結果。
- JSONL 是 canonical source；Markdown 是可由 JSONL 重建的 materialized view。
- JSONL append 必須避免產生半行 record；Markdown 必須先寫入暫存檔，再以 atomic rename 更新。
- Markdown 更新失敗不得回滾已完成下載或 JSONL record；可透過重建流程恢復。

### History record

每筆 machine-readable record 至少包含：

- `schema_version`
- `job_id`
- `item_id`
- `recorded_at`
- `url`
- `mode`
- `preset`
- `status`
- `error_code`
- `exit_code`
- `output_paths`
- `started_at`
- `finished_at`

安全與隱私規則：

- 不保存 cookie 內容、Authorization header、token 或完整 subprocess command。
- URL 是否保存由 history policy 控制；MVP 預設保存原始 URL，因為它是 archive identity 的重要部分。
- history 不得依賴目前 queue 是否仍存在。
- 重新執行同一 URL 必須產生新的 attempt record，不得覆寫舊歷史。

### Human-readable view

Markdown history 至少提供：

- 執行時間
- job/item identifier
- mode 與 preset
- URL
- status
- output path
- 失敗時的簡短 error code 與 remediation

Human-readable history 是檢視用 materialized view；machine-readable JSONL 才是程式處理的 canonical record。兩者不一致時，一律由 JSONL 重建 Markdown。

### History access

MVP 至少提供：

```text
ytak history
ytak history --format json
ytak history --format markdown
ytak history --limit N
```

history command 只讀取本地 history，不觸發網路請求或下載。

`history --format json` 輸出 JSON array；儲存檔仍維持 JSONL 格式。

## Process、timeout 與取消

`YtDlpDownloader` 必須：

- 使用 argument list，不使用 shell string interpolation。
- 明確傳入工作目錄與環境設定。
- 可捕捉 stdout/stderr。
- 支援 timeout。
- 支援 best-effort cancellation。
- 區分 process 啟動失敗、非零 exit、timeout 與 cancellation。
- 不把完整 stderr 直接放進 user-facing output；先做診斷整理。
- 不在 core 直接 print。

Playlist 不可只依賴一次 subprocess exit code。必要時要解析 yt-dlp 的 item-level output、progress event 或明確的後處理結果，以判斷 `succeeded`、`partial` 與 `failed`。

## CLI 契約

保留現有命令：

```text
ytak add URL...
ytak list
ytak clear
```

逐步加入：

```text
ytak inspect URL
ytak archive
  --preset video_720p|audio_mp3
  --dry-run
  --timeout SECONDS
  --output DIRECTORY
  --cookie-file PATH
```

CLI 原則：

- `--help` 不需要 credentials。
- `--dry-run` 不啟動下載，不需要 ffmpeg；是否需要 yt-dlp inspect 必須由命令語意決定。
- 錯誤訊息直接指出問題與下一步。
- 結束碼只反映 job 結果，不反映單一 print 是否成功。
- 不顯示 cookie 內容、token 或不必要的私人資料。

## 測試策略

測試外部行為與穩定契約，不測試無意義的私有實作細節。

### Domain/application tests

- request validation
- status aggregation
- successful job
- partial job
- skipped item
- timeout/cancelled item
- empty job
- error code mapping

### Infrastructure tests

使用 fake `ProcessRunnerPort`，不得在單元測試觸發真實下載：

- video preset argument mapping
- MP3 preset argument mapping
- retry/archive arguments
- subtitle/thumbnail flags
- output path mapping
- stderr diagnostic classification
- subprocess failure、timeout 與 cancellation
- credential path 不出現在敏感輸出

### Queue tests

- ordered deduplication
- blank/comment filtering where applicable
- missing file
- empty file
- malformed JSON
- schema version mismatch
- atomic or safe persistence behavior

### CLI tests

- help
- add/list/clear
- dry-run 不執行 downloader
- video-only/audio-only filtering
- exit code mapping
- concise error rendering

每個新 feature 至少新增一個正常案例與一個 failure/edge case。測試完成標準：

```bash
uv run pytest
uv run ruff check .
```

## 實作階段

### Phase 1：穩定契約

- 加入 Pydantic settings/request/result models。
- 定義 status、error code 與 job aggregation。
- 保持現有 queue CLI 可用。
- 補齊 queue 與 domain/application 測試。

### Phase 2：下載 adapter

- 建立 `DownloaderPort`。
- 將舊版 video/MP3 command mapping 移入 yt-dlp infrastructure adapter。
- 加入 fake process runner 測試。
- 實作 timeout、cancellation、structured diagnostics。

### Phase 3：CLI archive flow

- 加入 `ytak archive` 與 dry-run。
- 加入 output、preset、cookie、timeout 設定。
- 實作 per-item progress 與 final summary。
- 確認 exit code 與 job status 一致。
- 每個完成的 item 寫入 machine-readable 與 human-readable history。
- 加入唯讀的 `ytak history` 查詢。

### Phase 4：可靠性與文件

- playlist partial result
- queue schema version
- output validation
- runtime logging
- migration notes
- CI
- license 決策

### macOS prototype design baseline

目前 macOS SwiftUI prototype 的 review 基準如下；這些是 presentation/interaction decisions，
不改變 core contract：

- 使用 compact normal window；最小內容尺寸約為 680 × 460，主要元件在最小尺寸也應完整顯示。
- Add 區域使用單行 URL TextField，每次 Add 接受一個 URL；啟動後自動 focus，保留 macOS 原生
  cut/copy/paste/delete 鍵盤操作。
- Queue 使用固定高度的 compact horizontal rows，新增項目不應推動 Archive settings 的位置。
- Queue item 預設選擇 Video，並可個別選擇 Audio、Video 或兩者；不得讓 item 變成零輸出。
- Archive settings 顯示獨立的 Video 與 Audio storage path，各自提供 Choose… 與 Open。
- Appearance 使用 icon cycle（System → Light → Dark），預設 System，不使用下拉選單。
- Preview 提供固定可見的 Close action，不呈現 history 或 Destination summary row。
- prototype 只模擬 metadata、queue 與 status；實際 already-archived 判斷、skip/replace policy、
  以及同一 item 的 audio/video job fan-out 必須由 core integration 實作。

### macOS integration sequence

macOS production adapter 必須依序完成：

1. 透過 local versioned bridge 呼叫 `InspectUrl`。
2. 將一個 queue item 的 selected variants 映射為 core 的 parent/child archive plan。
3. 先執行 already-archived preflight，再由使用者確認 replace 或採用 skip。
4. 將 core terminal results 映射為 UI 的 succeeded、skipped、failed、partial、cancelled 與 timed_out。

Swift UI 不得直接建立 yt-dlp arguments、讀寫 core history JSONL，或複製 core 的 status aggregation。

### Phase 5：後續 adapter

只有在 core contract 穩定後，才實作：

- MCP stdio adapter
- macOS app
- job history
- notification
- advanced preset management

## Definition of Done

一個下載功能完成前，必須符合：

- 所有 public API 有 type hints 與 Google docstring。
- 每個新增 script 有 `# Path` 與 `# Brief` header。
- 下載邏輯位於 core，不在 CLI/MCP/macOS 重複。
- 設定與結果使用 Pydantic model，且 validation 有測試。
- 不依賴硬編碼使用者路徑。
- credentials、URL list、log、archive、media 不會寫入 Git tracked source。
- download/archive history 同時提供 JSONL 與 Markdown，且位於 user data directory。
- history record 可追溯 job、item、attempt、status 與 output path。
- timeout、取消、process failure 與 partial playlist 有明確狀態。
- `uv run pytest` 通過。
- `uv run ruff check .` 通過。
- 至少完成一次安全的 CLI smoke test，不觸發真實下載。
- 文件保持短、直接，只記錄使用者需要知道的契約與限制。

## 明確不在範圍內

- DRM 或 access-control bypass
- 自動取得或保存瀏覽器 cookies
- 雲端下載服務
- 未經確認的背景下載
- 以 MCP 或 macOS app 取代 core contract
- 複製 legacy repo 的硬編碼路徑、credential workflow 或 shell wrapper
- 為了 Clean Architecture 建立沒有實際測試或替換價值的抽象層
