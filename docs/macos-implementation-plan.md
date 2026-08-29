# YT Archive Kit macOS 實作計畫

_角色：Senior Product Development Lead_
_評估日期：2026-08-28 CST_
_適用範圍：macOS 原生 app、Python core integration、使用者可觀察的 archive workflow_

## 1. 執行摘要

目前專案已完成一個可操作、可視覺 review 的 SwiftUI prototype，但尚未形成可交付的 macOS 產品 vertical slice。

目前最重要的工作不是繼續堆疊 UI，而是先建立清楚、可測試且與既有 Python core 一致的 integration contract，然後以「Add → Inspect → Preview → Archive → Result」為主流程逐步接通。

建議採用以下產品路線：

1. 保留已核准的 compact UI baseline，不重新設計主視窗。
2. 先在 Python core 補足 macOS 所需的 inspect、multi-output request 與 preflight contract。
3. 以版本化、local-only 的 process bridge 連接 Swift app 與 Python core；不要在 Swift 端重複 yt-dlp、history 或 archive 邏輯。
4. 先交付 mock/fixture 可替換的 end-to-end vertical slice，再接真實 yt-dlp。
5. 將 already archived、skip/replace、partial、cancelled 與 timeout 視為產品狀態，不把它們壓縮成單一成功/失敗。

目前判定：

- Prototype UI：Conditionally approved
- Python core：可作為 archive execution foundation，但尚未滿足 macOS integration contract
- macOS production readiness：Not ready
- 下一個建議 stage：Core contract + bridge spike，而不是新增 UI polish

## 2. 產品目標與 MVP 邊界

### 2.1 目標使用者

個人使用者，想將自己有權保存的影片或音訊，以可重複執行、可追蹤、local-first 的方式保存到本機。

### 2.2 macOS MVP promise

使用者可以：

1. 貼上一個 HTTP(S) URL。
2. 取得可理解的影片/playlist metadata。
3. 將一個 queue item 選為 Video、Audio 或兩者。
4. 在 Preview 中確認 metadata、輸出變體與目的地。
5. 執行 archive。
6. 看到每個 item 的明確結果，包括 succeeded、skipped、failed、partial、cancelled、timed_out。
7. 重新開啟 app 後，仍能查詢本機 archive history。

### 2.3 明確不屬於第一個 macOS MVP

- DRM 或 access-control bypass
- 內建帳號登入流程
- 雲端同步
- 自動監控頻道或 playlist
- 背景常駐 menu bar utility
- 跨裝置通知
- 進階 preset editor
- 將 Python runtime 打包成完整 signed/notarized release
- 一次貼上多個 URL 的 batch editor
- 在 Swift 端自行解析 yt-dlp output 或維護第二份 domain model

這些項目可在 production vertical slice 穩定後另行規劃。

## 3. 現況評估

### 3.1 已完成且有證據的部分

#### macOS prototype

位置：`apps/macos/Sources/YTArchiveKitDemo/main.swift`

已具備：

- compact normal window
- 680 × 460 啟動尺寸與最小尺寸基線
- 單行 URL TextField，每次 Add 一個 URL
- 啟動後 focus URL 欄位
- 原生 TextField cut/copy/paste/delete 行為
- Paste button 作為滑鼠操作 fallback
- 固定約 90px queue region
- horizontal queue row
- 每個 item 的 Audio / Video 獨立 toggle
- 防止 item 變成零輸出
- per-item remove 與 clear
- Video / Audio 分離的 output root
- Choose… 與 Open actions
- Preview 固定 Close action 與 cancel shortcut
- System → Light → Dark appearance cycle
- mock archive status transition

#### Python core

位置：`packages/yt_archive_core/`

已具備：

- `ArchiveRequest` 與 URL/preset validation
- `ArchiveMode`、`ArchiveStatus`
- `ArchiveItemResult`、`ArchiveJobResult`
- job-level status aggregation
- item-level result preservation
- `DownloaderPort`
- `ProcessRunnerPort`
- yt-dlp command builder 與 process adapter
- timeout/cancellation error mapping
- output existence validation
- archive skip mapping
- playlist item observation 與 partial failure mapping
- JSONL canonical history 與 Markdown materialized view
- queue persistence 與 schema/error handling
- CLI archive、dry-run、history 基礎能力

### 3.2 目前驗證結果

於 repository root 執行：

```text
uv run pytest
```

結果：

```text
69 passed, 3 skipped
```

執行：

```text
uv run ruff check .
```

結果：

```text
All checks passed!
```

執行：

```text
git diff --check
```

結果：passed。

於 `apps/macos/` 執行：

```text
swift build
```

結果：Build complete。

再以 `swift run` 啟動後，已確認實際 `YT Archive Kit` window 開啟，compact baseline 可見。

### 3.3 工作樹狀態

目前存在既有、未提交且與 macOS baseline 分開的修改：

```text
M .gitignore
M README.md
M apps/cli/src/ytak_cli/__main__.py
M packages/yt_archive_core/src/yt_archive_core/infrastructure/yt_dlp.py
M tests/test_config.py
?? 99_session_closeout_audit_2026-08-28.md
```

本計畫不假設這些修改可任意重寫，也不包含將它們併入 macOS stage。

## 4. 主要差距與風險排序

### P0：阻擋 production integration

#### P0-1：macOS 與 core 沒有正式 integration contract

現況：Swift app 內的 `QueueItem`、`Preset`、`ItemStatus` 與 Python domain model 各自存在；目前只靠 mock state transition。

風險：後續容易出現兩份 status、preset、path、error semantics，造成 UI 顯示與 CLI/core 行為不一致。

解法：先定義 bridge DTO 與版本；Swift 只處理 UI state，Python core 保持唯一的 archive business authority。

#### P0-2：沒有 inspect use case

現況：Add 後直接產生 `Sample Video Title`、`Sample Channel` 或 `Sample Playlist`。

風險：Preview 無法驗證真實 metadata，也無法在 archive 前顯示可操作的錯誤。

解法：新增 `InspectUrl` application use case 與 `MetadataInspectorPort`，以 fixture/fake 先測試，再接 yt-dlp probe。

#### P0-3：multi-output 的 domain semantics 尚未定義

現況：Swift item 可同時選 Audio/Video，但 Python `ArchiveRequest` 目前只有單一 `mode` 與單一 `preset`。

風險：同一 item 的兩個輸出可能被錯誤地視為一個 process、共用一個 history result，或無法正確呈現 partial outcome。

解法：推薦將一個 selected variant 映射成一個明確的 child archive request；保留 parent item/job identity，以便 UI 聚合。

### P1：會導致 rework 或不可信結果

#### P1-1：already archived / skip/replace UX 尚未存在

SPEC 已要求 archive skip 與 `skipped` status，但 macOS 目前只有 mock completed。

需定義：

- preflight 如何判定既有 archive
- skip 是 per-variant 還是整個 item
- replace 是否需要使用者確認
- Audio 成功、Video skipped 時 parent item 顯示什麼

推薦預設：每個 variant 個別判定；全 variants skipped 時 parent 顯示 skipped；混合結果顯示 partial；replace 是明確的二次確認，不作預設。

#### P1-2：bridge lifecycle 未定義

需決定 Python core 是：

- 每次操作啟動一次 process
- app 啟動一個長駐 helper
- 透過已安裝 `ytak` executable 呼叫

推薦第一版：每個 use case 以一次 bounded subprocess 呼叫 versioned JSON protocol。它較容易測試、取消、清理 child process，也避免先承擔 daemon lifecycle。

#### P1-3：Swift app 沒有可自動化的 service seam

目前主要行為集中在單一 `main.swift`，mock function 直接修改 View state。

風險：難以對 Add validation、inspect error、archive cancellation 與 mixed result 做 deterministic test。

解法：在不過度抽象的前提下，拆成少量 model/service：`AppModel`、`ArchiveClient`、bridge DTO。UI 保留 presentation responsibility。

#### P1-4：UI status model 過窄

Swift 目前只有 queued、archiving、completed；無 failed、skipped、partial、cancelled、timed out。

解法：在 bridge contract 確認後，改成可呈現所有 domain terminal state，並指定 icon、色彩、message 與 retry eligibility。

### P2：可維護性、可用性與發佈風險

#### P2-1：runtime path 與 security UX 未接通

需要讓 macOS 顯示實際 user data/history 路徑，但不把 cookies、token、完整 command 或個人 URL 寫入 log。

#### P2-2：Swift UI test/acceptance test 尚未建立

至少需要 build smoke test、bridge fixture test，以及一個實際 window workflow check。不能只以 Swift compile 作為 UI 完成證據。

#### P2-3：distribution strategy 未決定

開發期可使用 workspace + local Python environment；正式發佈需要 self-contained runtime、code signing、notarization 與 ffmpeg/yt-dlp 依賴策略。

這不應阻擋第一個可運作 prototype integration，但必須在 release stage 前明確化。

## 5. 目標架構

```text
SwiftUI Views
    ↓
AppModel / UI state mapping
    ↓
ArchiveClient (small adapter contract)
    ↓
Versioned local JSON bridge
    ↓
Python application/core
    ↓
Inspect / Archive use cases
    ↓
Ports
    ↓
yt-dlp, filesystem, history
```

### Ownership rules

- SwiftUI：輸入、顯示、使用者互動、取消按鈕、presentation state。
- macOS adapter：將 UI request 轉成 bridge request，將 bridge result 轉成 UI state；不建構 yt-dlp flags。
- Bridge：transport、protocol version、bounded process lifecycle；不持有產品規則。
- Python application：inspect/archive orchestration、status aggregation、history lifecycle。
- Python domain：request/result invariants、variant identity、parent/child outcome semantics。
- Infrastructure：yt-dlp、filesystem、subprocess、history persistence。

## 6. 建議的穩定 contract

### 6.1 Bridge envelope

每次 request/response 都使用明確版本：

```json
{
  "protocol_version": 1,
  "request_id": "uuid",
  "operation": "inspect|preview|preflight|archive|cancel",
  "payload": {}
}
```

Response：

```json
{
  "protocol_version": 1,
  "request_id": "uuid",
  "ok": true,
  "payload": {},
  "error": null
}
```

錯誤必須有 stable code 與 concise message；不得回傳 cookie、token 或完整 subprocess command。

### 6.2 Inspect contract

Input：

- one original URL
- optional timeout
- optional credential path reference，但不傳 credential content

Output 至少包含：

- canonical/original URL policy
- title
- uploader/channel
- playlist title optional
- playlist item count optional
- availability/validation outcome
- inspect status
- actionable error code/message

Inspect 結果不是 archive history terminal result，不應寫入 download history。

### 6.3 Archive contract

Parent request：

- job_id
- item_id
- source URL
- resolved metadata reference or metadata snapshot
- selected variants
- video/audio output roots
- preset/config
- dry-run flag
- timeout

Variant request：

- variant_id
- parent item_id
- mode
- preset
- resolved output root

每個 variant 都產生 terminal result；parent item 由 child results 聚合：

- 全部 succeeded/skipped：可呈現成功完成
- 全部 skipped：skipped
- 有成功與失敗：partial
- 全部 failed：failed
- cancellation/timeout：保留已完成 child results，再聚合為 partial 或對應 cancellation policy

### 6.4 Configuration precedence

由高到低：

1. 明確的本次 UI request
2. app persistent settings
3. platform default

Video 與 Audio root 必須獨立保存。手動選擇的 root 是 explicit override；不得被 preset default 靜默覆蓋。

### 6.5 URL policy

- URL field 仍維持單行、一次一個 URL。
- Add 前先做非空與 HTTP(S) validation。
- 原始 URL identity 不任意 normalize；若要 canonicalize，需在 contract 中分開保存 original 與 canonical value。
- Add 失敗時不建立 queue item。
- Inspect failure 時保留 item 並顯示 retry/remove，而不是產生假 metadata。

## 7. 分階段實作計畫

每個 stage 都遵循：讀取邊界 → 最小 vertical slice → 測試正常與失敗案例 → build/lint → 行為 audit → focused commit。不得把既有未提交修改混入 stage。

### Stage 0：基線與產品 contract 凍結

目標：確保目前視覺 baseline 可重現，並記錄下一個 integration seam。

工作：

- 保留 `apps/macos/` 現有 680 × 460 layout。
- 將 mock-only 行為與 deferred integration 清楚寫入 README/plan。
- 建立 manual acceptance checklist：empty queue、populated queue、minimum size、Preview open/close、appearance cycle、folder actions。
- 確認不新增 UI polish 來掩蓋 contract gap。

驗收：

- `swift build` passed。
- `swift run` 實際 window 可開啟。
- 最小尺寸下 populated queue 不跑版。
- Preview 可開啟並以 Close/cancel 關閉。

狀態：已大致完成；仍應在新增 code 前補一次 populated queue 的實際 review。

### Stage 1：Core inspect 與 multi-output contract

目標：先使 Python core 能描述 macOS 需要的真實操作。

工作：

- 定義 metadata/inspection domain model。
- 新增 `MetadataInspectorPort`，只在確有 fake/real substitution 價值時建立。
- 新增 `InspectUrl` use case。
- 擴充 archive request，使一個 parent item 可明確包含多個 selected variants，或以 parent/child request model 表達。
- 定義 already-archived preflight result 與 skip/replace policy。
- 定義 parent/variant result aggregation。
- 加入正常、inspect failure、mixed variant 與 all-skipped tests。
- 不接 Swift UI、不觸發真實網路測試。

預期檔案邊界：

- `packages/yt_archive_core/src/yt_archive_core/domain.py`
- `packages/yt_archive_core/src/yt_archive_core/application.py` 或拆出 use-case module
- `packages/yt_archive_core/src/yt_archive_core/ports.py`
- 對應 `tests/test_domain.py`、`tests/test_application.py` 與新 contract tests
- `SPEC.md` / `docs/architecture.md`

驗收：

- core 可用 fake inspector/archive runner 完成整條 application flow。
- mixed Audio/Video 結果不丟失 child identity。
- `skipped` 不被誤判為 `succeeded`。
- 無真實下載、無 credential 依賴。

### Stage 2：Versioned local bridge spike

目標：證明 Swift 與 Python 可以透過可取消、可測試的 local protocol 通訊。

工作：

- 決定 bridge executable 入口與開發期啟動方式。
- 實作 stdin/stdout JSON request/response protocol。
- protocol version、request_id、operation、error envelope 固定化。
- 明確分離 stdout protocol 與 stderr diagnostics。
- 支援 bounded timeout、SIGINT/cancellation、child cleanup。
- 建立 Python protocol tests 與 Swift-side fixture/client tests。
- 不先打包 Python runtime。

驗收：

- inspect request 可由 fixture response 完成。
- malformed JSON、unknown version、unknown operation 有穩定錯誤。
- timeout/cancel 不留下 child process。
- bridge output 不包含 credential content 或完整 command。

### Stage 3：macOS Add → Inspect vertical slice

目標：移除 Add 後的假 metadata，交付第一個真實 user-visible integration slice。

工作：

- 拆出 `AppModel` 或等價的 observable state owner。
- 拆出小型 `ArchiveClient`，由 Swift adapter 呼叫 bridge。
- Add 後顯示 inspecting 狀態。
- 成功時填入 title/channel/playlist metadata。
- 失敗時保留 URL、顯示 actionable error、提供 retry/remove。
- URL field 保持 native editing 行為，不加 global Cmd-V shortcut。
- 保留既有 compact layout 與固定 queue 高度。
- 將 mock data 改為明確的 fixture mode；不可讓 fixture 看起來像真實下載完成。

驗收：

- valid fixture URL 會顯示 fixture metadata。
- invalid URL 不建立 item。
- inspector failure 不產生假 title。
- populated queue 在 680 × 460 下仍可用。
- UI 不直接依賴 yt-dlp flags 或 Python filesystem schema。

### Stage 4：Preview 與 archive dry-run

目標：讓 Preview 顯示將執行的真實 plan，而不啟動下載。

工作：

- 將 Preview 綁定 resolved metadata 與 selected variants。
- 顯示 per-variant destination、skip/preflight decision 與 preset。
- 以 bridge 呼叫 core dry-run/preview operation。
- 明確標示「不會下載」。
- 所有變長內容放入 ScrollView；Close 固定在 header。
- 加入 Preview fixture tests 與 manual visual review。

驗收：

- Preview 與 Archive 使用同一份 resolved plan。
- dry-run 不需要 ffmpeg，不啟動實際下載。
- Audio/Video 混選的 destination 與 status 不互相覆蓋。

### Stage 5：macOS real archive execution

目標：將 Archive button 接到 core，並完整呈現終態。

工作：

- Archive action 送出 parent/variant request。
- 顯示 item/variant progress 與 terminal result。
- 支援 succeeded、skipped、failed、partial、cancelled、timed_out。
- 支援 user cancellation，並驗證 child process cleanup。
- 保留 archive result 與 history identity。
- 執行後重新讀取或接收 canonical history reference，不在 Swift 自己寫 history JSON/Markdown。
- 不以 process exit code 取代 item-level outcome。

驗收：

- fake downloader 可驗證完整 success/mixed failure/cancel/timeout flow。
- 有輸出檔案才可呈現 succeeded。
- archive skip 顯示 skipped。
- 混合 child outcomes 顯示 partial。
- history 可由 core 產生且 identifiers 一致。

### Stage 6：本機設定、history 與恢復

目標：讓 app 成為可重複使用的 local-first 工具，而非一次性 session。

工作：

- 持久化 Video/Audio roots、appearance 與必要 app settings。
- 提供 history read-only view 或最小 history action。
- app 啟動時從固定 user data root 載入設定/history metadata。
- malformed/unknown-version runtime data 顯示可操作錯誤。
- 不把 runtime data 寫進 repository。
- 定義 queue 是否持久化；若持久化，使用已版本化 queue schema。

驗收：

- 重開 app 後設定可恢復。
- history 不依賴目前 queue 存在。
- legacy/malformed data 的處理有 tests。
- history read 不觸發網路或下載。

### Stage 7：release hardening

目標：評估是否可以交付給非開發者使用。

工作：

- 決定 Python runtime、yt-dlp、ffmpeg 的 distribution strategy。
- 建立 signed/notarized app feasibility spike。
- 建立 clean-machine installation test。
- 加入 app launch diagnostic/path command 或 UI。
- 檢查 privacy、license、OSS acknowledgments。
- 加入 opt-in real-service acceptance tests；預設仍 network-free。
- 對所有外部 process、logs、crash reports 做 credential/privacy audit。

驗收：

- 能在沒有 uv 的乾淨環境中安裝與啟動，或文件明確標示為 developer-only build。
- signed/notarized 限制與 deferred items 明確記錄。
- 不宣稱 release-ready，除非 real-service、distribution 與 security gaps 都有 evidence。

## 8. 測試與驗證策略

### Core

每個新 contract 至少涵蓋：

- valid request
- invalid/blank/non-HTTP URL
- inspect success
- inspect failure
- one selected variant
- Audio + Video selected variants
- all variants skipped
- mixed success/skipped/failed
- output validation failure
- timeout
- cancellation
- history persistence failure
- malformed/unknown protocol input

### Bridge

- request/response round trip
- protocol version rejection
- request_id preservation
- stderr not mixed into stdout JSON protocol
- bounded timeout
- cancellation and child cleanup
- no secrets in output

### macOS UI

手動 acceptance baseline：

- 680 × 460 minimum content size
- empty queue
- one populated item
- multiple populated items
- mixed Audio/Video selection
- zero-output prevention
- Add/Inspect success
- Add/Inspect failure
- Preview open/close/cancel
- Archive progress and terminal states
- folder Choose/Open
- appearance cycle
- relaunch settings/history recovery

每次 UI state-changing 修改後，必須實際啟動 app 並檢查 window；`swift build` 不能取代 UI verification。

### Repository baseline

每個 Python stage：

```bash
uv sync
uv run pytest
uv run ruff check .
git diff --check
```

每個 macOS stage：

```bash
cd apps/macos
swift build
swift run
```

不執行真實下載作為一般 verification；real-service tests 必須 opt-in、isolated 且明確標示 skipped 不等於 verified。

## 9. Commit 與變更隔離策略

- 不修改或重寫目前既有未提交 CLI/core/docs work。
- 每個 stage 只 stage 明確相關檔案。
- 每個 stage 一個 focused conventional commit。
- 例：
  - `feat(core): add url inspection contract`
  - `feat(core): model archive variants`
  - `feat(macos): connect add flow to local bridge`
  - `feat(macos): render archive terminal states`
- 不提交 cookies、browser exports、personal URLs、queue data、logs、downloaded media 或 build artifacts。
- commit 前後都執行 `git status --short`，不可宣稱 worktree clean 而未驗證。

## 10. 預先決策與推薦答案

### Decision A：macOS 如何呼叫 Python core？

推薦：第一版使用 versioned local JSON bridge，每個 operation 一個 bounded subprocess。

理由：符合 adapter boundary、可隔離測試、容易取消與清理；比先建立長駐 daemon 或把 Python 重寫成 Swift 風險低。

### Decision B：同一 item 同時 Audio + Video 如何執行？

推薦：每個 variant 是獨立 child request/result，parent item 負責聚合。

理由：能正確表達一個成功、一個失敗或一個 skipped；history 與 retry 也能維持 identity。

### Decision C：Add 後 inspect 失敗是否移除 URL？

推薦：保留 item，顯示錯誤並提供 retry/remove。

理由：保留使用者輸入、避免重新貼上 URL；但不得建立假的 metadata 或允許 Archive 繞過 unresolved state。

### Decision D：預設遇到 already archived 怎麼做？

推薦：skip；replace 必須是明確的 user action/confirmation。

理由：符合 local archive 的安全預設，避免意外覆寫已存在的檔案。

### Decision E：何時處理 signed/notarized distribution？

推薦：完成 Stage 5 後開始 feasibility spike，Stage 7 才作 release gate。

理由：過早處理 packaging 會分散 core/UI integration；但不能等到最後才發現 Python/ffmpeg runtime 無法分發。

## 11. Definition of Done

macOS integration MVP 完成需同時滿足：

- Add → Inspect → Preview → Archive → Result 可在 fixture/fake environment 完整走通。
- UI 不再以假 metadata 或假 completed status 冒充 real behavior。
- core 是唯一的 archive/status/history business authority。
- Audio/Video variants 有獨立 identity、destination、status 與 retry semantics。
- skipped、partial、failed、cancelled、timed_out 都可被使用者辨識。
- timeout/cancellation 不留下由 app 啟動的 child processes。
- history identifiers 與結果一致，寫入失敗不覆蓋原始 result。
- 680 × 460 minimum window 下，empty 與 populated queue 都不跑版。
- `uv run pytest`、`uv run ruff check .`、`swift build` 通過。
- 至少一個 fixture-based bridge acceptance test 與一個實際 window manual acceptance evidence。
- credentials、tokens、personal URLs、logs、media 與 runtime data 不進 Git。
- 已清楚列出尚未完成的 distribution、real-service、signing/notarization 限制。

## 12. 本次結論與下一步

本次沒有修改 production code，只新增本計畫文件。

最適合立即開始的下一個 implementation stage 是 Stage 1：先建立 core inspect/multi-output/preflight contract，再做 Stage 2 bridge spike。若跳過這一步直接修改 Swift UI，會把目前的 mock-only 結構延伸成第二套不一致的業務模型。

第一個 stage 完成後，才應開始真正的 macOS production integration；目前 UI baseline 應視為 regression reference，而不是繼續擴張的功能實作。
