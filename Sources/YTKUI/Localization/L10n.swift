// Path: Sources/YTKUI/Localization/L10n.swift
// Brief: Provide Traditional Chinese and English UI strings switching instantaneously from AppSettings.

import Foundation
import YTKCore

public struct L10n: Sendable {
    public let language: AppLanguage

    public init(_ language: AppLanguage) {
        self.language = language
    }

    private func t(_ zh: String, _ en: String) -> String {
        language == .zhHant ? zh : en
    }

    public var locale: Locale {
        Locale(identifier: language.rawValue)
    }

    // MARK: - Sidebar & Window
    public var sidebarQueue: String { t("下載佇列", "Queue") }
    public var sidebarSearch: String { t("搜尋 YouTube", "Search") }
    public var sidebarWatchlist: String { t("追蹤清單", "Watchlist") }
    public var sidebarHistory: String { t("歷史紀錄", "History") }
    public var appSubtitle: String { t("影音歸檔工具", "Media Archiver") }
    public var settingsTooltip: String { t("設定 (⌘,)", "Settings (⌘,)") }

    public func appearanceLabel(_ mode: AppearanceMode) -> String {
        switch mode {
        case .system: return t("跟隨系統", "System")
        case .light: return t("淺色模式", "Light")
        case .dark: return t("深色模式", "Dark")
        }
    }

    public func appearanceTooltip(_ mode: AppearanceMode) -> String {
        t("外觀：\(appearanceLabel(mode))（點擊切換）", "Appearance: \(appearanceLabel(mode)) (Click to cycle)")
    }

    // MARK: - Update Banner
    public func appUpdateAvailableBanner(latest: String, current: String) -> String {
        t("有新版 YTK \(latest) 可下載（目前：\(current)）", "YTK \(latest) is available (current: \(current)).")
    }
    public var openReleasePageButton: String { t("前往下載", "Download…") }

    public func updateAvailableBanner(latest: String, current: String?) -> String {
        let cur = current ?? t("未知", "unknown")
        return t("有新版 yt-dlp \(latest) 可更新（目前：\(cur)）", "yt-dlp \(latest) is available (current: \(cur)).")
    }

    public var updatingLabel: String { t("更新中…", "Updating…") }
    public var updateNow: String { t("立即更新", "Update Now") }
    public var later: String { t("稍後", "Later") }

    public var invalidURLBanner: String {
        t("請貼上有效的 HTTP(S) 網址。", "Paste one or more valid HTTP(S) URLs.")
    }
    public var duplicateURLBanner: String {
        t("這些連結已在佇列中。", "All pasted URL(s) are already in the queue.")
    }
    public func fileMissingBanner(_ filename: String) -> String {
        t("磁碟上已找不到檔案：\(filename)", "File no longer exists on disk: \(filename)")
    }

    // MARK: - Notifications
    public var notifyCompleteTitle: String { t("YTK 下載完成", "YTK Download Complete") }
    public var notifyPartialTitle: String { t("YTK 部分完成", "YTK Partially Completed") }
    public func notifyPartialBody(_ title: String) -> String {
        t("\(title) 已完成，但部分項目失敗。", "\(title) finished with some failed items.")
    }
    public var notifyFailedTitle: String { t("YTK 下載失敗", "YTK Download Failed") }

    // MARK: - Update Status
    public var checkingUpdatesStatus: String { t("正在檢查 GitHub Releases…", "Checking GitHub Releases…") }
    public func appUpdateAvailableStatus(_ version: String) -> String {
        t("有新版 YTK 可下載：v\(version)", "YTK update available: v\(version)")
    }
    public func appUpToDateStatus(_ version: String) -> String {
        t("YTK 已是最新版本（\(version)）", "YTK is up to date (\(version)).")
    }
    public func updateAvailableStatus(_ version: String) -> String {
        t("有新版可安裝：\(version)", "Update available: \(version)")
    }
    public func upToDateStatus(_ version: String) -> String {
        t("yt-dlp 已是最新版本（\(version)）", "yt-dlp is up to date (\(version)).")
    }
    public var installingUpdateStatus: String {
        t("正在下載並驗證 SHA-256…", "Downloading and verifying SHA-256…")
    }
    public func updatedToStatus(_ version: String) -> String {
        t("已更新 yt-dlp 至 \(version)", "Updated yt-dlp to \(version).")
    }
    public var restoredBundledStatus: String {
        t("已還原為 YTK.app 內嵌版本。", "Restored bundled yt-dlp version.")
    }
    public func updateFailedBanner(_ detail: String) -> String {
        t("更新 yt-dlp 失敗：\(detail)", "yt-dlp update failed: \(detail)")
    }

    // MARK: - Auth Test Formatting
    public func localizedAuthResult(_ result: AuthTestResult) -> String {
        if result.ok {
            let source = result.sourceMode.map { cookieSourceDisplay($0) } ?? ""
            let title = result.verifiedTitle ?? ""
            if !title.isEmpty {
                return t("驗證成功（\(source)）— 已讀取「\(title)」", "Success (\(source)) — verified against \"\(title)\".")
            }
            return t("驗證成功（\(source)）", "Success (\(source)).")
        }
        switch result.errorCode {
        case "not_signed_in":
            return t("尚未登入 YouTube，請先點擊「登入 YouTube…」。", "Not signed in yet. Click \"Sign in to YouTube…\" first.")
        case "credentials_missing":
            return t("找不到 Cookies 檔案，請重新選擇有效的 cookies.txt。", "Cookie file not found. Select a valid cookies.txt first.")
        default:
            return result.message
        }
    }

    public var signInNotCompleteError: String {
        t("尚未偵測到有效的 YouTube 登入工作階段，請先完成 Google 登入再按「儲存工作階段」。",
          "No active YouTube sign-in session found yet. Complete Google sign-in first, then click Save Session.")
    }

    public var backTooltip: String { t("上一頁", "Back") }
    public var reloadTooltip: String { t("重新載入", "Reload") }
    public var resetFilterButton: String { t("重設篩選", "Reset Filter") }
    public var dismissTooltip: String { t("關閉", "Dismiss") }
    public var toggleCompletedTooltip: String { t("展開或收合已完成項目", "Expand or collapse completed items") }

    // MARK: - Queue View
    public var urlPlaceholder: String {
        t("貼上 YouTube 影片、Shorts 或播放清單連結（或直接拖放連結到此視窗）", "Paste a YouTube video, Shorts, or playlist URL (or drop links anywhere)")
    }
    public var clearURLTooltip: String { t("清除連結", "Clear URL") }
    public var pasteButton: String { t("貼上", "Paste") }
    public var pasteTooltip: String { t("從剪貼簿貼上單筆或多行連結", "Paste single or multi-line URLs from clipboard") }
    public var addButton: String { t("加入", "Add") }
    public var openVideoFolderTooltip: String { t("點擊開啟影片資料夾", "Click to open Video folder") }
    public var openAudioFolderTooltip: String { t("點擊開啟音訊資料夾", "Click to open Audio folder") }
    public var ytDlpMissingBadge: String { t("找不到 yt-dlp", "yt-dlp not found") }

    public var emptyQueueTitle: String { t("佇列目前是空的", "Queue is empty") }
    public var emptyQueueHint: String {
        t("在上方貼上網址、按「貼上」匯入多行連結，或直接拖放網址進來。", "Paste a URL above, click Paste for multi-line URLs, or drag links into this window.")
    }

    public func activeDownloadsSummary(active: Int, max: Int) -> String {
        t("進行中 \(active) 個任務（上限 \(max) 並行）", "\(active) active (max \(max) concurrent)")
    }

    public func queueCountSummary(_ count: Int) -> String {
        t("佇列共 \(count) 個項目", "\(count) item(s) in queue")
    }

    public var clearCompleted: String { t("清除已完成", "Clear Completed") }
    public var cancelAll: String { t("全部取消", "Cancel All") }
    public var archiveAll: String { t("開始歸檔", "Archive All") }
    public func archiveAllButton(count: Int) -> String {
        count > 0
            ? t("開始歸檔（\(count)）", "Archive All (\(count))")
            : archiveAll
    }

    // Replace Alert
    public var alreadyArchivedTitle: String { t("項目已存在於歸檔中", "Already Archived") }
    public var cancel: String { t("取消", "Cancel") }
    public var skipArchived: String { t("略過已歸檔", "Skip Archived") }
    public var replaceExisting: String { t("覆寫重新下載", "Replace Existing") }
    public func alreadyArchivedMessage(_ count: Int) -> String {
        t("有 \(count) 個項目已存在於歸檔紀錄且檔案仍在磁碟上。要略過它們，還是重新下載並覆寫？",
          "\(count) item(s) already exist in your archive and on disk. Skip them or download again and replace?")
    }

    // Queue Groups & Metadata
    public func queueGroupTitle(_ kind: QueueGroupKind) -> String {
        switch kind {
        case .active: return t("下載中", "Downloading")
        case .inspecting: return t("解析影片資訊中", "Fetching Video Info")
        case .attention: return t("需要注意", "Needs Attention")
        case .queued: return t("待開始", "Ready to Start")
        case .completed: return t("已完成", "Completed")
        }
    }

    public var queuedNextStepHint: String {
        t("選好格式後按 ▶ 或右下角「開始歸檔」", "Choose format, then click ▶ or Archive All")
    }
    public var startAllQueuedButton: String { t("全部開始", "Start All") }

    public var retryAllIssuesButton: String { t("全部重試", "Retry All") }
    public var videoTitleLabel: String { t("影片", "Video") }
    public var channelLabel: String { t("頻道", "Channel") }
    public var authorLabel: String { t("作者", "Author") }

    public func labeled(_ label: String, _ value: String) -> String {
        language == .zhHant ? "\(label)：\(value)" : "\(label): \(value)"
    }

    // Queue Item Row
    public func playlistBadge(_ count: Int) -> String {
        t("播放清單 • \(count) 部", "Playlist • \(count) items")
    }

    public func statusLabel(_ status: ArchiveStatus) -> String {
        switch status {
        case .queued: return t("待開始", "Ready")
        case .inspecting: return t("解析影片資訊中…", "Fetching Info…")
        case .downloading: return t("下載中…", "Downloading…")
        case .succeeded: return t("已完成", "Completed")
        case .skipped: return t("已略過", "Skipped")
        case .partial: return t("部分完成", "Partial")
        case .failed: return t("失敗", "Failed")
        case .cancelled: return t("已取消", "Cancelled")
        case .timedOut: return t("已逾時", "Timed Out")
        case .inspectionFailed: return t("解析失敗", "Inspect Failed")
        }
    }

    public var preparingProgress: String { t("準備中…", "Preparing…") }
    public var authPromptHint: String { t("YouTube 要求登入驗證。", "YouTube requested sign-in cookies.") }
    public func authPromptHint(for kind: AuthFailureGuidanceKind, mode: CookieSourceMode) -> String {
        switch kind {
        case .browserCookieAccess:
            return t(
                "讀取瀏覽器 Cookies 失敗（可能缺少權限或瀏覽器鎖檔）。建議開啟驗證設定並改用「YouTube 登入」。",
                "Could not read browser cookies (missing permission or locked database). Open Auth Settings and switch to YouTube Login."
            )
        case .sessionExpired:
            return t(
                "YouTube 登入工作階段已失效，請開啟驗證設定重新登入後再重試。",
                "Your YouTube session expired. Open Auth Settings to sign in again, then retry."
            )
        case .privateOrMembersOnly:
            return t(
                "此影片為私人或頻道會員限定，需以具備觀看權限的帳號登入 YouTube。",
                "This video is private or members-only. Sign in with an account that has access."
            )
        case .signInRequired:
            if mode == .none {
                return t(
                    "YouTube 要求登入驗證。請開啟驗證設定並登入 YouTube，完成後回來重試。",
                    "YouTube requested sign-in verification. Open Auth Settings, sign in to YouTube, then retry."
                )
            }
            return t(
                "YouTube 仍要求驗證，請開啟驗證設定重新登入或測試 Cookies。",
                "YouTube still requires verification. Open Auth Settings to sign in again or test cookies."
            )
        }
    }
    public var authSettingsButton: String { t("開啟驗證設定…", "Auth Settings…") }
    public func retryAuthFailedButton(count: Int) -> String {
        t("重試受影響的項目（\(count)）", "Retry Affected Items (\(count))")
    }
    public var authSuccessNextStepHint: String {
        t("設定已生效，可關閉此視窗回到佇列重試。", "Ready — close Settings or click retry to resume affected items.")
    }
    public var cancelTooltip: String { t("取消", "Cancel") }
    public var downloadNowTooltip: String { t("立即下載", "Download now") }
    public var retryTooltip: String { t("重試", "Retry") }
    public var revealInFinderTooltip: String { t("在 Finder 中顯示", "Reveal in Finder") }
    public var removeTooltip: String { t("從佇列移除", "Remove from queue") }
    public func failedItemLine(index: Int?, title: String) -> String {
        let prefix = index.map { "#\($0) " } ?? ""
        return t("失敗：\(prefix)\(title)", "Failed: \(prefix)\(title)")
    }
    public func moreFailedItems(_ count: Int) -> String {
        t("…另外還有 \(count) 個項目失敗", "…and \(count) more")
    }

    // MARK: - History View
    public var searchHistoryPlaceholder: String { t("搜尋標題、頻道或網址", "Search title, channel, or URL") }
    public var filterAll: String { t("全部", "All") }
    public var filterCompleted: String { t("已完成", "Completed") }
    public var filterIssues: String { t("異常", "Issues") }
    public var refreshHistoryTooltip: String { t("重新整理歷史紀錄", "Refresh history") }
    public var clearButton: String { t("清除", "Clear") }
    public var clearHistoryTitle: String { t("確定清除歷史紀錄？", "Clear Archive History?") }
    public var clearHistoryAction: String { t("清除紀錄", "Clear History") }
    public var clearHistoryMessage: String {
        t("只會清除 history.jsonl 中的紀錄，不會刪除磁碟上已下載的影音檔案。",
          "This removes history records from history.jsonl. Downloaded media files on disk will not be deleted.")
    }
    public var emptyHistoryTitle: String { t("尚無歸檔紀錄", "No archive history yet") }
    public var emptyHistoryFiltered: String { t("找不到符合條件的紀錄", "No matching history records") }
    public var revealButton: String { t("顯示檔案", "Reveal") }
    public var fileMissingHint: String { t("檔案已移動或刪除", "File moved/deleted") }
    public var requeueTooltip: String { t("重新加入佇列", "Add back to Queue") }

    // MARK: - Settings View
    public var tabGeneral: String { t("一般", "General") }
    public var tabFormats: String { t("格式", "Formats") }
    public var tabAuth: String { t("驗證", "Auth") }
    public var tabTools: String { t("工具", "Tools") }
    public var tabUpdates: String { t("更新", "Updates") }

    public var sectionOutputFolders: String { t("輸出資料夾", "Output Folders") }
    public var videoFolderLabel: String { t("影片資料夾", "Video Folder") }
    public var audioFolderLabel: String { t("音訊資料夾", "Audio Folder") }
    public var resetFoldersButton: String { t("還原預設資料夾", "Reset to Defaults") }
    public var defaultFoldersNote: String {
        t("預設：影片 ~/Movies/YTK、音訊 ~/Music/YTK", "Defaults: Video ~/Movies/YTK, Audio ~/Music/YTK")
    }
    public var chooseButton: String { t("選擇…", "Choose…") }
    public var openButton: String { t("開啟", "Open") }

    public var sectionBehavior: String { t("介面與行為", "Interface & Behavior") }
    public var languageLabel: String { t("顯示語言", "Language") }
    public var appearancePickerLabel: String { t("外觀主題", "Appearance") }
    public func concurrentDownloadsLabel(_ count: Int) -> String {
        t("同時下載任務數：\(count)", "Concurrent downloads: \(count)")
    }
    public var gentlePacingToggle: String {
        t("帳號保護節流模式（降低風控機率）", "Account Protection Pacing (reduce bot-check risk)")
    }
    public var gentlePacingHint: String {
        t("啟用後固定單任務依序下載、批次解析自動間隔 1 秒，並在影片下載前加入 5–15 秒隨機延遲與字幕請求間隔。",
          "Caps concurrency to 1, serializes batch metadata inspects, and adds 5–15s randomized download delays plus request/subtitle pacing.")
    }
    public var backgroundNotifyToggle: String {
        t("App 在背景時發送完成／失敗系統通知", "Notify when background downloads finish")
    }

    public var sectionDefaultFormat: String { t("新項目的預設格式", "Default Format for New Queue Items") }
    public var presetsLabel: String { t("預設勾選", "Presets") }
    public var mp3AudioQualityLabel: String { t("預設 MP3 音質", "Default MP3 Quality") }
    public func mp3AudioQualityDisplay(_ quality: MP3AudioQuality) -> String {
        switch quality {
        case .bestVBR: return t("最佳 VBR（預設，約 245 kbps）", "Best VBR (Default, ~245 kbps)")
        case .kbps320: return t("320 kbps（高音質 CBR）", "320 kbps (High CBR)")
        case .kbps256: return t("256 kbps", "256 kbps")
        case .kbps192: return t("192 kbps（均衡）", "192 kbps (Balanced)")
        case .kbps128: return t("128 kbps（較小檔案）", "128 kbps (Smaller file)")
        }
    }
    public var defaultFormatNote: String {
        t("影片優先輸出 QuickTime 相容 MP4；音訊依上方音質設定輸出 MP3 並嵌入封面。",
          "Videos prefer QuickTime-compatible MP4; audio extracts to MP3 at the selected quality with cover art.")
    }

    public var sectionSubtitles: String { t("影片字幕", "Subtitles (Video)") }
    public var downloadSubtitlesToggle: String { t("下載字幕", "Download subtitles") }
    public var includeAutoSubsToggle: String {
        t("無人工字幕時補抓自動字幕", "Fallback to auto-generated subtitles")
    }
    public var subtitleOutputModeLabel: String { t("字幕輸出方式", "Subtitle Output") }
    public func subtitleOutputModeDisplay(_ mode: SubtitleOutputMode) -> String {
        switch mode {
        case .embedOnly: return t("僅內嵌至 MP4", "Embed in MP4 only")
        case .embedAndKeepSRT: return t("內嵌至 MP4 並保留 .srt", "Embed in MP4 + keep .srt")
        case .standaloneSRTOnly: return t("僅存為獨立 .srt 檔", "Save standalone .srt only")
        }
    }
    public var subtitleLanguagesLabel: String { t("字幕語言（逗號分隔）", "Languages (comma-separated)") }

    public var sectionArchivalExtras: String { t("封存附加檔（僅影片）", "Archival Extras (Video Only)") }
    public var saveDescriptionToggle: String { t("保存影片說明（.description）", "Save video description (.description)") }
    public var saveInfoJSONToggle: String { t("保存乾淨中繼資料（.info.json）", "Save cleaned metadata (.info.json)") }
    public var saveThumbnailToggle: String { t("保存獨立封面檔（.jpg）", "Save standalone thumbnail (.jpg)") }
    public var archivalExtrasHint: String {
        t("附加檔將以相同前綴存放在影片同目錄（不影響 MP3 音訊）；.info.json 會自動過濾暫時性串流網址。",
          "Saved alongside the video file using matching filenames (MP3 audio is untouched); .info.json strips transient stream URLs.")
    }

    public var sectionAuth: String { t("YouTube 身分驗證（選用）", "YouTube Authentication (Optional)") }
    public var authGuideTitle: String { t("為什麼需要驗證？", "Why is authentication needed?") }
    public var authGuideBody: String {
        t("YouTube 有時會對未登入的請求顯示「請登入以確認你不是機器人」，或要求驗證才能讀取特定影片。驗證預設關閉，僅在你主動啟用時才會傳送 Cookie，絕不寫入紀錄或日誌。",
          "YouTube occasionally asks anonymous requests to sign in to confirm you're not a bot. Authentication is off by default and strictly opt-in; cookies are never logged or saved to history.")
    }
    public var cookieSourceLabel: String { t("驗證方式", "Auth Mode") }

    public func cookieSourceDisplay(_ mode: CookieSourceMode) -> String {
        switch mode {
        case .none: return t("關閉", "None")
        case .appSession: return t("YouTube 登入", "YouTube Login")
        case .browser: return t("瀏覽器", "Browser")
        case .file: return t("Cookies 檔", "Cookies File")
        }
    }

    public var authNoneHint: String {
        t("不讀取也不傳送任何 Cookie。若遇到 YouTube 要求登入，建議切換到「YouTube 登入」。",
          "No cookies are read or sent. Switch to YouTube Login if YouTube asks to sign in.")
    }
    public var authSignedInStatus: String { t("已登入（工作階段已安全儲存於本機）", "Signed in (session saved locally)") }
    public var authNotSignedInStatus: String { t("尚未登入", "Not signed in") }
    public var signInAgainButton: String { t("重新登入…", "Sign In Again…") }
    public var signInButton: String { t("登入 YouTube…", "Sign in to YouTube…") }
    public var signOutButton: String { t("登出", "Sign Out") }
    public var authAppSessionHint: String {
        t("推薦方式：在 App 內隔離視窗登入，無需 macOS 完整磁碟權限或 Chrome 鑰匙圈授權，跨任何 Mac 都穩定。本機檔案權限設為 0600，建議使用副帳號登入。",
          "Recommended: signs in via an isolated in-app window with zero Full Disk Access or Keychain prompts. Saved locally with 0600 permissions; a secondary Google account is recommended.")
    }

    public var browserLabel: String { t("瀏覽器", "Browser") }
    public var browserProfilePlaceholder: String {
        t("Profile 名稱或資料夾路徑（選填，例如 Profile 1 或 ~/...）", "Profile name or folder path (optional, e.g. Profile 1 or ~/...)")
    }
    public func browserPermissionHint(_ browser: SupportedBrowser) -> String {
        switch browser {
        case .firefox:
            return t("Firefox 不加密 Cookie 資料庫，通常不需額外 macOS 權限；讀取時若失敗可先關閉 Firefox。",
                     "Firefox stores cookies unencrypted and typically needs no extra macOS prompts.")
        case .safari:
            return t("Safari 需先至「系統設定 → 隱私權與安全性 → 完整磁碟取用權限」勾選 YTK。",
                     "Safari requires granting Full Disk Access to YTK in System Settings → Privacy & Security.")
        case .chrome, .brave, .edge, .vivaldi, .opera, .chromium:
            return t("Chromium 瀏覽器需 macOS 鑰匙圈授權解密，且瀏覽器開啟中可能會鎖住資料庫。",
                     "Chromium browsers require macOS Keychain permission and may lock the database while open.")
        }
    }

    public var cookiesFilePlaceholder: String { t("Netscape 格式 cookies.txt 路徑", "Path to Netscape cookies.txt") }
    public var cookiesFileHint: String {
        t("可透過瀏覽器外掛（如 Get cookies.txt LOCALLY）匯出後指定此處；絕不寫入紀錄或日誌。",
          "Export Netscape cookies.txt from a browser extension and select it here. Never logged or saved to history.")
    }
    public var testAuthButton: String { t("測試驗證 / Cookies", "Test Auth / Cookies") }
    public var testingAuthStatus: String { t("正在連線 YouTube 測試…", "Testing with YouTube…") }

    // Tools & Updates tab
    public var sectionYTKApp: String { t("YTK 應用程式", "YTK App") }
    public var checkAppUpdatesOnLaunchToggle: String {
        t("啟動時背景檢查 YTK 新版（僅提示，前往 GitHub Releases 下載）", "Check for YTK app updates on launch (opens GitHub Releases)")
    }
    public func downloadAppVersionButton(_ version: String) -> String {
        t("下載 v\(version)…", "Download v\(version)…")
    }
    public var sectionYtDlpEngine: String { t("yt-dlp 下載引擎", "yt-dlp Engine") }
    public var versionLabel: String { t("版本", "Version") }
    public var sourceLabel: String { t("來源", "Source") }
    public var unavailableLabel: String { t("無法取得", "Unavailable") }
    public var notFoundLabel: String { t("找不到", "Not Found") }
    public var checkOnLaunchToggle: String {
        t("啟動時背景檢查 yt-dlp 新版（僅提示，經確認後才下載）", "Check for yt-dlp updates on launch (prompts before downloading)")
    }
    public var checkForUpdateButton: String { t("檢查更新", "Check for Update") }
    public func installVersionButton(_ version: String) -> String {
        t("安裝 \(version)", "Install \(version)")
    }
    public var resetToBundledButton: String { t("還原內嵌版", "Reset to Bundled") }
    public var sectionBundledHelpers: String { t("內嵌輔助工具", "Bundled Helpers") }
    public var sectionCustomOverrides: String { t("進階自訂路徑（選填）", "Custom Overrides (Optional)") }
    public var customYtDlpPlaceholder: String { t("自訂 yt-dlp 執行檔路徑", "Custom yt-dlp binary path") }
    public var customFFmpegPlaceholder: String { t("自訂 ffmpeg bin 資料夾路徑", "Custom ffmpeg bin directory") }

    public func binarySourceLabel(_ source: BinarySource) -> String {
        switch source {
        case .custom: return t("自訂路徑", "Custom Path")
        case .managedUpdate: return t("已更新（Application Support）", "Updated (Application Support)")
        case .appBundle: return t("YTK.app 內嵌", "Bundled in YTK.app")
        case .vendorDev: return t("本地開發目錄", "Local Vendor (Dev)")
        case .systemFallback: return t("系統（Homebrew / PATH）", "System (Homebrew/PATH)")
        }
    }

    // Sign-in Sheet
    public var signInSheetTitle: String { t("登入 YouTube", "Sign in to YouTube") }
    public var signInSheetSubtitle: String {
        t("請完成 Google 登入（建議使用副帳號），完成後點右側「儲存工作階段」。",
          "Sign in with Google (a secondary account is recommended), then click Save Session.")
    }
    public var sessionReadyBadge: String { t("已偵測到登入狀態，請按「儲存工作階段」", "Session ready — click Save Session") }
    public var signInWaitingBadge: String { t("請先在下方完成 Google / YouTube 登入…", "Sign in to Google / YouTube below first…") }
    public var saveSessionButton: String { t("儲存工作階段", "Save Session") }

    // Quit Alert
    public var quitAlertTitle: String { t("仍有下載任務進行中", "Downloads in Progress") }
    public func quitAlertBody(_ count: Int) -> String {
        t("目前還有 \(count) 個下載任務正在執行。結束 App 將會中止下載並乾淨清理所有 yt-dlp / ffmpeg 子行程。",
          "\(count) active download(s) are still running. Quitting will stop them and clean up all background yt-dlp/ffmpeg processes.")
    }
    public var stopAndQuitButton: String { t("中止下載並結束", "Stop Downloads & Quit") }
    public var keepRunningButton: String { t("繼續執行", "Keep Running") }

    // MARK: - Watchlist
    public var watchlistPlaceholder: String {
        t("貼上 YouTube 頻道或播放清單網址（支援多行）…", "Paste YouTube channel or playlist URL(s) (one per line)…")
    }
    public var watchlistInputHint: String {
        t("支援 @頻道、@頻道/shorts、/channel/... 或播放清單；手動點擊檢查更新，不做背景輪詢。",
          "Supports @channel, @channel/shorts, /channel/..., or playlists. Manual check only — no background polling.")
    }
    public var watchlistInvalidURLError: String {
        t("請貼上有效的 YouTube 頻道或播放清單網址。", "Paste a valid YouTube channel or playlist URL.")
    }
    public var watchlistSingleVideoError: String {
        t("單支影片請直接加入「下載佇列」；追蹤清單僅支援頻道或播放清單。",
          "Standalone videos belong in Queue. Watchlist accepts channel or playlist URLs.")
    }
    public var watchlistDuplicateError: String {
        t("這些頻道或播放清單已在追蹤清單中。", "All pasted channel(s) or playlist(s) are already in Watchlist.")
    }
    public var emptyWatchlistTitle: String { t("追蹤清單是空的", "Your Watchlist is Empty") }
    public var emptyWatchlistHint: String {
        t("加入常看的 YouTube 頻道或播放清單，之後按「檢查更新」即可增量抓出尚未歸檔的新影片（預設每次最多 5 支）。",
          "Add YouTube channels or playlists you follow, then click Check for Updates to enqueue only newly uploaded videos (default limit: 5).")
    }
    public var watchlistChannelBadge: String { t("頻道", "Channel") }
    public var watchlistPlaylistBadge: String { t("播放清單", "Playlist") }
    public func watchlistLatestLimitLabel(_ count: Int) -> String {
        t("最新 \(count) 支", "Latest \(count)")
    }
    public var watchlistLatestLimitTooltip: String {
        t("每次檢查更新最多加入佇列的新影片數（1–50）", "Maximum new videos enqueued per check (1–50)")
    }
    public var watchlistCheckNowButton: String { t("檢查更新", "Check") }
    public var watchlistCheckAllButton: String { t("全部檢查更新", "Check All for Updates") }
    public func watchlistCheckingProgress(completed: Int, total: Int) -> String {
        t("正在檢查更新（\(completed)/\(total)）…", "Checking updates (\(completed)/\(total))…")
    }
    public var watchlistCheckingSingle: String { t("正在檢查更新…", "Checking for updates…") }
    public var watchlistMarkExistingButton: String { t("標記舊片已歸檔", "Mark Existing Archived") }
    public var watchlistMarkExistingTooltip: String {
        t("將此來源目前的既有影片標記為已歸檔，不加入佇列，之後只抓新上傳影片。",
          "Snapshot current videos as already archived without downloading, so future checks only pick up new uploads.")
    }
    public var watchlistMarkExistingConfirmTitle: String { t("將既有影片標記為已歸檔？", "Mark Existing Videos as Archived?") }
    public func watchlistMarkExistingConfirmMessage(title: String) -> String {
        t("這會把「\(title)」目前最新的既有影片標記為已看過且不加入下載佇列，之後按「檢查更新」只會抓出新上傳的影片。",
          "This records the current videos in \"\(title)\" as already archived without enqueuing them. Future checks will only add newly uploaded videos.")
    }
    public var watchlistMarkExistingConfirmAction: String { t("標記為已歸檔", "Mark as Archived") }
    public var watchlistNeverChecked: String { t("尚未檢查", "Never checked") }
    public func watchlistLastChecked(_ timestamp: String) -> String {
        t("上次檢查：\(timestamp)", "Last checked: \(timestamp)")
    }
    public func watchlistTrackedCount(_ count: Int) -> String {
        t("已略過 \(count) 支", "\(count) skipped")
    }
    public var watchlistResetSkippedButton: String { t("重設", "Reset") }
    public var watchlistResetSkippedTooltip: String {
        t("清除已略過紀錄，之後按「檢查更新」即可重新把還沒下載的影片加入佇列。",
          "Clear skipped markers so undownloaded videos can be queued on the next check.")
    }
    public var watchlistResetConfirmTitle: String { t("清除已略過紀錄？", "Clear Skipped Markers?") }
    public func watchlistResetConfirmMessage(title: String, count: Int) -> String {
        t("這會清除「\(title)」的 \(count) 筆已略過標記，下次按「檢查更新」時尚未下載的影片將可重新加入佇列。",
          "This clears \(count) skipped marker(s) for \"\(title)\". Undownloaded videos will be eligible on the next check.")
    }
    public var watchlistResetConfirmAction: String { t("確認清除", "Clear Markers") }
    public var watchlistUpToDate: String { t("已是最新（無新影片）", "Up to date (0 new)") }
    public func watchlistAddedCount(_ count: Int) -> String {
        t("已加入 \(count) 支新影片至佇列", "Added \(count) new video(s) to Queue")
    }
    public func watchlistAddedAndCapped(added: Int, remaining: Int) -> String {
        t("已加入 \(added) 支新影片至佇列（另有 \(remaining) 支待下次檢查）",
          "Added \(added) new video(s) to Queue (\(remaining) more deferred by limit)")
    }
    public func watchlistBaselineMarked(_ count: Int) -> String {
        t("已將 \(count) 支既有影片標記為已歸檔", "Marked \(count) existing video(s) as archived")
    }
    public func watchlistNoticeAdded(count: Int) -> String {
        t("已將 \(count) 支新影片加入下載佇列。", "Added \(count) new video(s) to Queue.")
    }
    public func watchlistNoticeBaseline(count: Int, title: String) -> String {
        t("已將「\(title)」的 \(count) 支既有影片標記為已歸檔。", "Marked \(count) existing video(s) in \"\(title)\" as archived.")
    }
    public var watchlistNoticeAllUpToDate: String {
        t("檢查完成：所有追蹤來源皆為最新，沒有新影片。", "Check complete: all watchlist sources are up to date.")
    }
    public func watchlistNoticeBatchWithErrors(added: Int, failed: Int) -> String {
        if added > 0 {
            return t("已加入 \(added) 支新影片，但有 \(failed) 個來源檢查失敗（請見下方卡片）。",
                     "Added \(added) new video(s), but \(failed) source(s) failed to check (see cards below).")
        }
        return t("有 \(failed) 個來源檢查失敗，請查看下方卡片錯誤訊息。",
                 "\(failed) source(s) failed to check. See card error details below.")
    }
    public var viewQueueButton: String { t("前往下載佇列", "View Queue") }
    public func watchlistCountSummary(_ count: Int) -> String {
        t("追蹤中：\(count) 個來源", "\(count) tracked source(s)")
    }
    public var cancelChecksButton: String { t("停止檢查", "Stop") }
    public var openInBrowserTooltip: String { t("在瀏覽器開啟", "Open in Browser") }

    // MARK: - In-App YouTube Search
    public var searchPlaceholder: String {
        t("輸入關鍵字、頻道名稱或歌名搜尋 YouTube…", "Search YouTube by keyword, channel, or song…")
    }
    public var searchInputHint: String {
        t("透過內建 yt-dlp 本地搜尋 YouTube，無需 API Key；可直接加入下載佇列或追蹤頻道。",
          "Searches YouTube locally via bundled yt-dlp — no API key needed. Add results directly to Queue or Watchlist.")
    }
    public var searchButton: String { t("搜尋", "Search") }
    public var searchStopButton: String { t("停止", "Stop") }
    public var clearSearchTooltip: String { t("清除搜尋關鍵字與結果", "Clear search query and results") }
    public var resetSearchButton: String { t("清除搜尋", "Clear Search") }
    public var searchingStatus: String { t("正在搜尋 YouTube…", "Searching YouTube…") }
    public func searchResultLimitOption(_ count: Int) -> String {
        t("\(count) 筆", "\(count) results")
    }
    public var emptySearchTitle: String { t("直接搜尋 YouTube", "Search YouTube Directly") }
    public var emptySearchHint: String {
        t("輸入關鍵字即可找到影片並一鍵加入「下載佇列」，或把創作者頻道直接加入「追蹤清單」。",
          "Enter a keyword to find videos and add them straight to Queue, or follow their channel in Watchlist.")
    }
    public func noSearchResultsTitle(_ query: String) -> String {
        t("找不到「\(query)」的搜尋結果", "No results found for \"\(query)\"")
    }
    public func searchResultSummary(count: Int, query: String) -> String {
        t("「\(query)」共找到 \(count) 筆結果", "\(count) result(s) for \"\(query)\"")
    }
    public var addToQueueButton: String { t("加入佇列", "Queue") }
    public var inQueueBadge: String { t("已在佇列", "In Queue") }
    public var followChannelButton: String { t("追蹤頻道", "Watchlist") }
    public var inWatchlistBadge: String { t("已追蹤", "Tracked") }
    public func searchAddedToQueueNotice(_ title: String) -> String {
        t("已加入下載佇列：\(title)", "Added to Queue: \(title)")
    }
    public func searchAddedToWatchlistNotice(_ channel: String) -> String {
        t("已加入追蹤清單：\(channel)", "Added channel to Watchlist: \(channel)")
    }
    public var viewWatchlistButton: String { t("前往追蹤清單", "View Watchlist") }
    public var liveBadge: String { t("直播", "LIVE") }
    public var liveStreamNotQueueableTooltip: String {
        t("進行中的直播無法直接歸檔，請等直播結束後再下載。", "Active live streams cannot be archived yet. Wait until the stream ends.")
    }
    public func searchViewsCount(_ count: Int) -> String {
        if language == .zhHant {
            if count >= 100_000_000 {
                return String(format: "%.1f 億次觀看", Double(count) / 100_000_000.0)
            }
            if count >= 10_000 {
                return String(format: "%.1f 萬次觀看", Double(count) / 10_000.0)
            }
            return "\(count) 次觀看"
        } else {
            if count >= 1_000_000_000 {
                return String(format: "%.1fB views", Double(count) / 1_000_000_000.0)
            }
            if count >= 1_000_000 {
                return String(format: "%.1fM views", Double(count) / 1_000_000.0)
            }
            if count >= 1_000 {
                return String(format: "%.1fK views", Double(count) / 1_000.0)
            }
            return "\(count) views"
        }
    }
}
