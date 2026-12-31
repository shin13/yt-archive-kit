// Path: Sources/YTKUI/State/AppState.swift
// Brief: Observable application state bridging YTKCore services with SwiftUI views, caching, and safe task lifecycles.

import AppKit
import Foundation
import Observation
import SwiftUI
import UserNotifications
import YTKCore

public enum SidebarTab: String, CaseIterable, Identifiable, Sendable {
    case queue = "Queue"
    case search = "Search"
    case watchlist = "Watchlist"
    case history = "History"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .queue: return "tray.and.arrow.down"
        case .search: return "magnifyingglass"
        case .watchlist: return "play.square.stack"
        case .history: return "clock.arrow.circlepath"
        }
    }
}

public struct SearchNotice: Equatable, Sendable {
    public let message: String
    public let destinationTab: SidebarTab?

    public init(message: String, destinationTab: SidebarTab? = nil) {
        self.message = message
        self.destinationTab = destinationTab
    }
}

public struct WatchlistNotice: Equatable, Sendable {
    public let message: String
    public let addedToQueueCount: Int
    public let isWarning: Bool

    public init(message: String, addedToQueueCount: Int = 0, isWarning: Bool = false) {
        self.message = message
        self.addedToQueueCount = addedToQueueCount
        self.isWarning = isWarning
    }
}

public enum SettingsTab: String, Hashable, Sendable {
    case general
    case formats
    case auth
    case tools
    case updates
}

private struct TrackedInspectTask {
    let token: UUID
    let task: Task<Void, Never>
}

@MainActor
@Observable
public final class AppState {
    public var selectedTab: SidebarTab = .queue
    public var selectedSettingsTab: SettingsTab = .general
    public var urlInput: String = ""
    public var queue: [QueueItem] = []
    public var searchQuery: String = ""
    public var searchResultLimit: Int = YouTubeSearchService.defaultLimit
    public var searchResults: [YouTubeSearchResult] = []
    public var lastSearchQuery: String?
    public var isSearchingYouTube: Bool = false
    public var searchErrorCode: String?
    public var searchErrorMessage: String?
    public var searchNotice: SearchNotice?
    public var watchlistURLInput: String = ""
    public var watchlist: [WatchlistEntry] = []
    public var checkingWatchlistEntryIDs: Set<UUID> = []
    public var watchlistBatchCompleted: Int = 0
    public var watchlistBatchTotal: Int = 0
    public var watchlistNotice: WatchlistNotice?
    public var history: [HistoryRecord] = []
    public var existingPathByRecordID: [UUID: String] = [:]
    public var settings: AppSettings
    public var systemColorScheme: ColorScheme = YTKTheme.currentSystemColorScheme()

    public var toolchain: ResolvedToolchain
    public var appVersion: String = AppUpdateChecker.currentAppVersion()
    public var availableAppUpdate: AppUpdateCheckResult?
    public var isCheckingAppUpdate: Bool = false
    public var appUpdateStatusMessage: String?
    public var appUpdateBannerDismissed: Bool = false

    public var ytDlpVersion: String?
    public var availableUpdate: YtDlpUpdateCheckResult?
    public var isCheckingUpdate: Bool = false
    public var isInstallingUpdate: Bool = false
    public var updateStatusMessage: String?
    public var updateBannerDismissed: Bool = false

    public var isTestingAuth: Bool = false
    public var authTestResult: AuthTestResult?
    public var hasSavedYouTubeSession: Bool = false

    public var pendingArchiveItemIDs: [UUID] = []
    public var pendingAlreadyArchivedIDs: Set<UUID> = []
    public var alreadyArchivedCount: Int = 0
    public var showingReplaceConfirmation: Bool = false
    public var bannerError: String?

    private let appPaths: AppPaths
    private let settingsStore: SettingsStore
    private let queueStore: QueueStore
    private let watchlistStore: WatchlistStore
    private let historyStore: HistoryStore
    private let binaryResolver: BinaryResolver
    private let updater: YtDlpUpdater
    private let appUpdateChecker: AppUpdateChecker
    private let coordinator: ArchiveCoordinator
    private let watchlistService: WatchlistService
    private let searchService: YouTubeSearchService
    private var inspectTasks: [UUID: TrackedInspectTask] = [:]
    private var archiveTasks: [UUID: Task<Void, Never>] = [:]
    private var watchlistTasks: [UUID: TrackedInspectTask] = [:]
    private var watchlistBatchTask: TrackedInspectTask?
    private var searchTask: TrackedInspectTask?
    private var versionRefreshTask: Task<Void, Never>?
    private var historyLoadTask: Task<Void, Never>?
    private var isPreflighting = false
    private var updateGeneration: Int = 0
    private var hasBootstrapped = false
    private var themeObserver: NSObjectProtocol?

    public init(
        appPaths: AppPaths = .live,
        binaryResolver: BinaryResolver? = nil,
        processRunner: ProcessRunnerProtocol = POSIXProcessRunner()
    ) {
        self.appPaths = appPaths
        self.settingsStore = SettingsStore(fileURL: appPaths.settingsFile)
        self.queueStore = QueueStore(fileURL: appPaths.queueFile)
        self.watchlistStore = WatchlistStore(fileURL: appPaths.watchlistFile)
        self.historyStore = HistoryStore(fileURL: appPaths.historyFile)

        let resolvedSettings = settingsStore.load()
        self.settings = resolvedSettings
        YTKTheme.applyAppAppearance(resolvedSettings.appearance)

        let resolver = binaryResolver ?? BinaryResolver(appPaths: appPaths)
        self.binaryResolver = resolver
        self.toolchain = resolver.resolveToolchain(settings: resolvedSettings)
        self.updater = YtDlpUpdater(appPaths: appPaths, processRunner: processRunner)
        self.appUpdateChecker = AppUpdateChecker()
        self.coordinator = ArchiveCoordinator(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: processRunner,
            historyStore: historyStore
        )
        self.watchlistService = WatchlistService(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: processRunner,
            historyStore: historyStore
        )
        self.searchService = YouTubeSearchService(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: processRunner
        )
        self.queue = queueStore.load()
        self.watchlist = watchlistStore.load()
        self.hasSavedYouTubeSession = FileManager.default.fileExists(atPath: appPaths.sessionCookiesFile.path)
        self.reloadHistory()

        self.themeObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.systemColorScheme = YTKTheme.currentSystemColorScheme()
                if self.settings.appearance == .system {
                    YTKTheme.applyAppAppearance(.system)
                }
            }
        }
    }

    public var resolvedColorScheme: ColorScheme {
        YTKTheme.resolvedColorScheme(for: settings.appearance, systemScheme: systemColorScheme)
    }

    public var canResetOutputFolders: Bool {
        settings.videoOutputRoot != AppPaths.defaultVideoRootPath
            || settings.audioOutputRoot != AppPaths.defaultAudioRootPath
    }

    public func resetOutputFoldersToDefaults() {
        settings.videoOutputRoot = AppPaths.defaultVideoRootPath
        settings.audioOutputRoot = AppPaths.defaultAudioRootPath
        persistSettings()
    }

    public var l10n: L10n {
        L10n(settings.language)
    }

    public var activeDownloadCount: Int {
        queue.filter { $0.status == .downloading }.count
    }

    public var hasActiveDownloads: Bool {
        activeDownloadCount > 0
    }

    public var isWatchlistBatchRunning: Bool {
        watchlistBatchTask != nil
    }

    public var isCheckingWatchlist: Bool {
        !checkingWatchlistEntryIDs.isEmpty || watchlistBatchTask != nil
    }

    public func isWatchlistEntryLocked(_ entryID: UUID) -> Bool {
        isWatchlistBatchRunning || checkingWatchlistEntryIDs.contains(entryID)
    }

    public var hasAnyActiveProcess: Bool {
        hasActiveDownloads
            || !inspectTasks.isEmpty
            || isCheckingWatchlist
            || !watchlistTasks.isEmpty
            || isSearchingYouTube
            || isTestingAuth
            || isInstallingUpdate
    }

    /// Exclude `.skipped` from batch Archive All so choosing Skip Archived doesn't re-trigger Replace prompts.
    public var readyToArchiveCount: Int {
        queue.filter { $0.status == .queued || ($0.status.canRetry && $0.status != .skipped) }.count
    }

    public var authFailedQueueCount: Int {
        queue.filter {
            QueueGroupKind.kind(for: $0.status) == .attention && $0.errorCode == "authentication_required"
        }.count
    }

    public var hasCompletedItems: Bool {
        queue.contains { $0.status == .succeeded || $0.status == .skipped }
    }

    public var canResetYtDlpToBundled: Bool {
        FileManager.default.fileExists(atPath: appPaths.managedYtDlpBinary.path)
    }

    public func existingPath(for record: HistoryRecord) -> String? {
        existingPathByRecordID[record.id]
    }

    public func bootstrap() async {
        guard !hasBootstrapped else { return }

        YTKTheme.applyAppAppearance(settings.appearance)
        refreshToolchain()
        reloadHistory()
        await refreshYtDlpVersion()

        guard !Task.isCancelled else { return }
        hasBootstrapped = true

        if settings.notifyOnBackgroundCompletion {
            requestNotificationAuthorizationIfBundled()
        }

        if settings.checkAppUpdatesOnLaunch {
            await checkForAppUpdate(userInitiated: false)
        }

        if settings.checkYtDlpUpdatesOnLaunch {
            await checkForYtDlpUpdate(userInitiated: false)
        }
    }

    public func persistSettings(refreshTools: Bool = false) {
        settings.maxConcurrentDownloads = min(
            max(settings.maxConcurrentDownloads, AppSettings.minConcurrency),
            AppSettings.maxConcurrency
        )
        systemColorScheme = YTKTheme.currentSystemColorScheme()
        YTKTheme.applyAppAppearance(settings.appearance)
        try? settingsStore.save(settings)

        if refreshTools {
            let previousURL = toolchain.ytDlp?.url
            refreshToolchain()
            if toolchain.ytDlp?.url != previousURL {
                scheduleYtDlpVersionRefresh()
            }
        }
    }

    public func ensureNotificationAuthorizationIfEnabled() {
        if settings.notifyOnBackgroundCompletion {
            requestNotificationAuthorizationIfBundled()
        }
    }

    public func refreshToolchain() {
        toolchain = binaryResolver.resolveToolchain(settings: settings)
    }

    public func scheduleYtDlpVersionRefresh() {
        versionRefreshTask?.cancel()
        versionRefreshTask = Task { [weak self] in
            // Short debounce avoids spawning subprocesses per keystroke in custom binary TextFields.
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            await self.refreshYtDlpVersion()
        }
    }

    public func refreshYtDlpVersion() async {
        guard let binary = toolchain.ytDlp else {
            ytDlpVersion = nil
            return
        }
        let targetURL = binary.url
        let version = await updater.readVersion(of: targetURL)
        guard !Task.isCancelled, toolchain.ytDlp?.url == targetURL else { return }
        ytDlpVersion = version
    }

    public func reloadHistory() {
        let store = historyStore
        historyLoadTask?.cancel()
        historyLoadTask = Task { [weak self] in
            let snapshot: ([HistoryRecord], [UUID: String]) = await Task.detached(priority: .utility) {
                let records = (try? store.readAll()) ?? []
                var cache: [UUID: String] = [:]
                for record in records where !record.outputPaths.isEmpty {
                    if let valid = OutputFileValidator.existingNonEmptyFiles(from: record.outputPaths).first {
                        cache[record.id] = valid
                    }
                }
                return (records, cache)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.history = snapshot.0
            self.existingPathByRecordID = snapshot.1
        }
    }

    public func clearHistory() {
        try? historyStore.clear()
        history = []
        existingPathByRecordID = [:]
    }

    @discardableResult
    public func addURLs(from rawText: String) -> Int {
        let extracted = URLParser.extractURLs(from: rawText)
        guard !extracted.isEmpty else {
            bannerError = l10n.invalidURLBanner
            return 0
        }

        let activeIdentities = Set(
            queue
                .filter { !$0.status.isTerminal }
                .map { URLParser.canonicalIdentity(for: $0.url) }
        )

        var addedCount = 0
        for url in extracted {
            let identity = URLParser.canonicalIdentity(for: url)
            if activeIdentities.contains(identity) {
                continue
            }
            let item = QueueItem(
                url: url,
                selection: settings.defaultSelection,
                status: .inspecting
            )
            queue.append(item)
            addedCount += 1
            startInspect(itemID: item.id, url: url)
        }

        if addedCount > 0 {
            bannerError = nil
            saveQueue()
        } else {
            bannerError = l10n.duplicateURLBanner
        }
        return addedCount
    }

    public func submitURLInput() {
        let added = addURLs(from: urlInput)
        if added > 0 || bannerError == l10n.duplicateURLBanner {
            urlInput = ""
        }
    }

    public func pasteFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.contains("\n") {
            _ = addURLs(from: trimmed)
        } else {
            urlInput = trimmed
        }
    }

    public func retryInspect(itemID: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == itemID }) else { return }
        queue[index].status = .inspecting
        queue[index].errorCode = nil
        queue[index].errorMessage = nil
        saveQueue()
        startInspect(itemID: itemID, url: queue[index].url)
    }

    public func toggleAudio(itemID: UUID) {
        guard let index = queue.firstIndex(where: { $0.id == itemID }),
              !queue[index].status.isActive,
              queue[index].status != .succeeded
        else { return }
        queue[index].selection.toggleAudio()
        saveQueue()
    }

    public func toggleVideoQuality(itemID: UUID, quality: VideoQuality) {
        guard let index = queue.firstIndex(where: { $0.id == itemID }),
              !queue[index].status.isActive,
              queue[index].status != .succeeded
        else { return }
        queue[index].selection.toggleVideoQuality(quality)
        saveQueue()
    }

    public func removeItem(itemID: UUID) {
        inspectTasks[itemID]?.task.cancel()
        inspectTasks[itemID] = nil
        archiveTasks[itemID]?.cancel()
        archiveTasks[itemID] = nil
        Task { await coordinator.cancelItem(itemID) }
        queue.removeAll { $0.id == itemID }
        saveQueue()
    }

    public func clearCompleted() {
        queue.removeAll { $0.status == .succeeded || $0.status == .skipped }
        saveQueue()
    }

    public func requestArchiveAll() {
        let targets = queue.filter { $0.status == .queued || ($0.status.canRetry && $0.status != .skipped) }
        guard !targets.isEmpty else { return }

        var archiveTargets: [QueueItem] = []
        for item in targets {
            if item.status == .inspectionFailed {
                retryInspect(itemID: item.id)
            } else {
                archiveTargets.append(item)
            }
        }
        if !archiveTargets.isEmpty {
            requestArchive(items: archiveTargets)
        }
    }

    public func startAllQueuedItems() {
        let queuedItems = queue.filter { $0.status == .queued }
        guard !queuedItems.isEmpty else { return }
        requestArchive(items: queuedItems)
    }

    public func retryAllAttentionItems() {
        let attentionItems = queue.filter { QueueGroupKind.kind(for: $0.status) == .attention }
        retryItems(attentionItems)
    }

    public func retryAuthFailedItems() {
        let authItems = queue.filter {
            QueueGroupKind.kind(for: $0.status) == .attention && $0.errorCode == "authentication_required"
        }
        retryItems(authItems)
    }

    private func retryItems(_ items: [QueueItem]) {
        guard !items.isEmpty else { return }

        var archiveTargets: [QueueItem] = []
        for item in items {
            if item.status == .inspectionFailed {
                retryInspect(itemID: item.id)
            } else {
                archiveTargets.append(item)
            }
        }
        if !archiveTargets.isEmpty {
            requestArchive(items: archiveTargets)
        }
    }

    public func requestArchive(itemID: UUID) {
        guard let item = queue.first(where: { $0.id == itemID }), !item.status.isActive else { return }
        if item.status == .inspectionFailed {
            retryInspect(itemID: itemID)
            return
        }
        requestArchive(items: [item])
    }

    public func confirmReplaceAndArchive() {
        let ids = pendingArchiveItemIDs
        let replaceIDs = pendingAlreadyArchivedIDs
        pendingArchiveItemIDs = []
        pendingAlreadyArchivedIDs = []
        alreadyArchivedCount = 0
        showingReplaceConfirmation = false
        launchArchive(itemIDs: ids, replaceItemIDs: replaceIDs)
    }

    public func confirmSkipArchivedAndRun() {
        let ids = pendingArchiveItemIDs
        let archivedIDs = pendingAlreadyArchivedIDs
        pendingArchiveItemIDs = []
        pendingAlreadyArchivedIDs = []
        alreadyArchivedCount = 0
        showingReplaceConfirmation = false

        // Mark already-archived items skipped in-memory without writing duplicate history records.
        var toDownload: [UUID] = []
        var mutated = false
        for id in ids {
            if archivedIDs.contains(id) {
                if let idx = queue.firstIndex(where: { $0.id == id }) {
                    queue[idx].status = .skipped
                    queue[idx].progress = nil
                    queue[idx].errorCode = nil
                    queue[idx].errorMessage = nil
                    mutated = true
                }
            } else {
                toDownload.append(id)
            }
        }
        if mutated {
            saveQueue()
        }
        if !toDownload.isEmpty {
            launchArchive(itemIDs: toDownload, replaceItemIDs: [])
        }
    }

    public func dismissReplacePrompt() {
        pendingArchiveItemIDs = []
        pendingAlreadyArchivedIDs = []
        alreadyArchivedCount = 0
        showingReplaceConfirmation = false
    }

    public func cancelItem(itemID: UUID) {
        if let inspect = inspectTasks.removeValue(forKey: itemID) {
            inspect.task.cancel()
        }
        if let archive = archiveTasks.removeValue(forKey: itemID) {
            archive.cancel()
        }
        if let idx = queue.firstIndex(where: { $0.id == itemID }), queue[idx].status == .inspecting {
            queue[idx].status = .cancelled
            queue[idx].progress = nil
            queue[idx].errorCode = "cancelled"
            queue[idx].errorMessage = nil
            saveQueue()
        }
        Task { await coordinator.cancelItem(itemID) }
    }

    public func cancelAllDownloads() {
        for tracked in inspectTasks.values {
            tracked.task.cancel()
        }
        inspectTasks.removeAll()
        for task in archiveTasks.values {
            task.cancel()
        }
        archiveTasks.removeAll()

        var mutated = false
        for idx in queue.indices where queue[idx].status == .inspecting {
            queue[idx].status = .cancelled
            queue[idx].progress = nil
            queue[idx].errorCode = "cancelled"
            queue[idx].errorMessage = nil
            mutated = true
        }
        if mutated {
            saveQueue()
        }
        cancelWatchlistChecks()
        cancelYouTubeSearch()
        Task { await coordinator.cancelAll() }
    }

    public nonisolated func terminateAllActiveProcessGroups(gracePeriodSeconds: TimeInterval = 1.5) {
        coordinator.terminateAllActiveProcessGroups(gracePeriodSeconds: gracePeriodSeconds)
    }

    public func requeueFromHistory(_ record: HistoryRecord) {
        selectedTab = .queue
        let selection: VariantSelection = {
            switch record.preset {
            case .audioMP3:
                return VariantSelection(includeAudio: true, videoQuality: nil)
            case .video720p:
                return VariantSelection(includeAudio: false, videoQuality: .p720)
            case .video1080p:
                return VariantSelection(includeAudio: false, videoQuality: .p1080)
            }
        }()

        let targetIdentity = URLParser.canonicalIdentity(for: record.url)
        if queue.contains(where: {
            !$0.status.isTerminal
                && URLParser.canonicalIdentity(for: $0.url) == targetIdentity
                && $0.selection == selection
        }) {
            bannerError = l10n.duplicateURLBanner
            return
        }

        let item = QueueItem(
            url: record.url,
            metadata: MediaMetadata(
                title: record.title,
                channel: record.channel,
                author: record.channel,
                playlistTitle: record.playlistTitle,
                webpageURL: record.url
            ),
            selection: selection,
            status: .queued
        )
        queue.append(item)
        saveQueue()
    }

    public func revealInFinder(path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded)
        guard FileManager.default.fileExists(atPath: url.path) else {
            bannerError = l10n.fileMissingBanner(url.lastPathComponent)
            return
        }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    public func openFolder(path: String) {
        let expanded = (path as NSString).expandingTildeInPath
        let url = URL(fileURLWithPath: expanded, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        NSWorkspace.shared.open(url)
    }

    public func chooseFolder(currentPath: String, title: String) -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        let expanded = (currentPath as NSString).expandingTildeInPath
        panel.directoryURL = URL(fileURLWithPath: expanded, isDirectory: true)
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return abbreviateHomePath(url.path)
    }

    public func chooseFile(title: String) -> String? {
        let panel = NSOpenPanel()
        panel.title = title
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return abbreviateHomePath(url.path)
    }

    public func saveYouTubeSession(cookies: [PortableCookie]) throws {
        try NetscapeCookieFormatter.saveSession(cookies: cookies, to: appPaths.sessionCookiesFile)
        hasSavedYouTubeSession = true
        settings.auth.mode = .appSession
        authTestResult = nil
        persistSettings()
    }

    public func clearYouTubeSession() {
        try? NetscapeCookieFormatter.clearSession(at: appPaths.sessionCookiesFile)
        hasSavedYouTubeSession = false
        authTestResult = nil
    }

    public func testAuthentication() async {
        guard !isTestingAuth else { return }
        isTestingAuth = true
        authTestResult = nil
        let currentSettings = settings
        defer { isTestingAuth = false }

        authTestResult = await coordinator.testAuthentication(settings: currentSettings)
    }

    public func checkForAppUpdate(userInitiated: Bool) async {
        guard !isCheckingAppUpdate else { return }
        isCheckingAppUpdate = true
        if userInitiated {
            appUpdateStatusMessage = l10n.checkingUpdatesStatus
        }
        defer { isCheckingAppUpdate = false }

        do {
            let result = try await appUpdateChecker.checkForUpdate(currentVersion: appVersion)
            availableAppUpdate = result
            if result.updateAvailable {
                appUpdateBannerDismissed = false
                appUpdateStatusMessage = l10n.appUpdateAvailableStatus(result.latestVersion)
            } else if userInitiated {
                appUpdateStatusMessage = l10n.appUpToDateStatus(result.currentVersion)
            }
        } catch {
            if userInitiated {
                appUpdateStatusMessage = error.localizedDescription
            }
        }
    }

    public func openAppReleasePage() {
        guard let url = availableAppUpdate?.release.releasePageURL else { return }
        NSWorkspace.shared.open(url)
    }

    public func checkForYtDlpUpdate(userInitiated: Bool) async {
        guard !isCheckingUpdate else { return }
        let generation = updateGeneration
        isCheckingUpdate = true
        if userInitiated {
            updateStatusMessage = l10n.checkingUpdatesStatus
        }
        defer { isCheckingUpdate = false }

        do {
            let result = try await updater.checkForUpdate(currentBinary: toolchain.ytDlp)
            guard generation == updateGeneration else { return }
            availableUpdate = result
            if result.updateAvailable {
                updateBannerDismissed = false
                updateStatusMessage = l10n.updateAvailableStatus(result.latestVersion)
            } else if userInitiated {
                updateStatusMessage = l10n.upToDateStatus(result.currentVersion ?? result.latestVersion)
            }
        } catch {
            if userInitiated {
                updateStatusMessage = error.localizedDescription
            }
        }
    }

    public func installAvailableUpdate() async {
        guard !isInstallingUpdate else { return }
        updateGeneration += 1
        isInstallingUpdate = true
        updateStatusMessage = l10n.installingUpdateStatus
        defer { isInstallingUpdate = false }

        do {
            let release: YtDlpReleaseInfo
            if let cached = availableUpdate?.release {
                release = cached
            } else {
                let checked = try await updater.checkForUpdate(currentBinary: toolchain.ytDlp)
                release = checked.release
            }
            let newVersion = try await updater.installUpdate(from: release)
            refreshToolchain()
            ytDlpVersion = newVersion
            availableUpdate = nil
            updateBannerDismissed = true
            updateStatusMessage = l10n.updatedToStatus(newVersion)
        } catch {
            updateStatusMessage = error.localizedDescription
            bannerError = l10n.updateFailedBanner(error.localizedDescription)
        }
    }

    public func resetYtDlpToBundled() async {
        updateGeneration += 1
        do {
            try updater.resetToBundled()
            refreshToolchain()
            await refreshYtDlpVersion()
            availableUpdate = nil
            updateStatusMessage = l10n.restoredBundledStatus
        } catch {
            updateStatusMessage = error.localizedDescription
        }
    }

    // MARK: - Private helpers

    private func startInspect(itemID: UUID, url: String) {
        let currentSettings = settings
        inspectTasks[itemID]?.task.cancel()
        let token = UUID()
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.inspectTasks[itemID]?.token == token {
                    self.inspectTasks[itemID] = nil
                }
            }
            do {
                let metadata = try await self.coordinator.inspect(url: url, settings: currentSettings)
                if Task.isCancelled { return }
                if let idx = self.queue.firstIndex(where: { $0.id == itemID }) {
                    self.queue[idx].metadata = metadata
                    self.queue[idx].status = .queued
                    self.queue[idx].errorCode = nil
                    self.queue[idx].errorMessage = nil
                    self.saveQueue()
                }
            } catch {
                if Task.isCancelled { return }
                if let idx = self.queue.firstIndex(where: { $0.id == itemID }) {
                    self.queue[idx].status = .inspectionFailed
                    if let inspectError = error as? MetadataInspectionError {
                        self.queue[idx].errorCode = inspectError.errorCode
                        self.queue[idx].errorMessage = inspectError.errorDescription
                    } else {
                        self.queue[idx].errorCode = "inspect_failed"
                        self.queue[idx].errorMessage = error.localizedDescription
                    }
                    self.saveQueue()
                }
            }
        }
        inspectTasks[itemID] = TrackedInspectTask(token: token, task: task)
    }

    private func requestArchive(items: [QueueItem]) {
        guard !isPreflighting, !showingReplaceConfirmation else { return }
        isPreflighting = true
        Task { [weak self] in
            guard let self else { return }
            defer { self.isPreflighting = false }
            let summary = await self.coordinator.preflight(items: items)
            if summary.hasAlreadyArchivedItems {
                self.pendingArchiveItemIDs = items.map(\.id)
                self.pendingAlreadyArchivedIDs = Set(summary.alreadyArchivedItemIDs)
                self.alreadyArchivedCount = summary.alreadyArchivedItemIDs.count
                self.showingReplaceConfirmation = true
            } else {
                self.launchArchive(itemIDs: items.map(\.id), replaceItemIDs: [])
            }
        }
    }

    private func launchArchive(itemIDs: [UUID], replaceItemIDs: Set<UUID>) {
        let currentSettings = settings
        var launchedSnapshots: [(QueueItem, Bool)] = []

        for itemID in itemIDs {
            guard let idx = queue.firstIndex(where: { $0.id == itemID }), !queue[idx].status.isActive else { continue }
            queue[idx].status = .downloading
            queue[idx].progress = DownloadProgress()
            queue[idx].errorCode = nil
            queue[idx].errorMessage = nil
            launchedSnapshots.append((queue[idx], replaceItemIDs.contains(itemID)))
        }

        guard !launchedSnapshots.isEmpty else { return }
        // Persist queue once for the whole batch instead of N synchronous disk writes.
        saveQueue()

        for (snapshot, shouldReplace) in launchedSnapshots {
            let itemID = snapshot.id
            archiveTasks[itemID]?.cancel()
            archiveTasks[itemID] = Task { [weak self] in
                guard let self else { return }
                defer { self.archiveTasks[itemID] = nil }
                if Task.isCancelled { return }

                let outcome = await self.coordinator.archiveItem(
                    snapshot,
                    settings: currentSettings,
                    replaceExisting: shouldReplace
                ) { [weak self] updatedID, progress in
                    Task { @MainActor [weak self] in
                        guard let self,
                              let rowIndex = self.queue.firstIndex(where: { $0.id == updatedID }),
                              self.queue[rowIndex].status == .downloading,
                              self.queue[rowIndex].progress != progress
                        else { return }
                        self.queue[rowIndex].progress = progress
                    }
                }

                if let rowIndex = self.queue.firstIndex(where: { $0.id == outcome.itemID }) {
                    self.queue[rowIndex].status = outcome.status
                    self.queue[rowIndex].progress = nil
                    self.queue[rowIndex].variantResults = outcome.variantResults
                    self.queue[rowIndex].errorCode = outcome.errorCode
                    self.queue[rowIndex].errorMessage = outcome.errorMessage
                    self.saveQueue()
                    self.reloadHistory()
                    self.postBackgroundNotificationIfNeeded(
                        title: self.queue[rowIndex].displayTitle,
                        status: outcome.status
                    )
                }
            }
        }
    }

    private func saveQueue() {
        try? queueStore.save(queue)
    }

    private func saveWatchlist() {
        try? watchlistStore.save(watchlist)
    }

    // MARK: - Watchlist Actions

    @discardableResult
    public func addWatchlistEntries(from rawText: String) -> Int {
        let lines = rawText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !lines.isEmpty else {
            bannerError = l10n.watchlistInvalidURLError
            return 0
        }

        var existingIdentities = Set(watchlist.map { WatchlistURLNormalizer.canonicalIdentity(for: $0.url) })
        var addedEntries: [WatchlistEntry] = []
        var sawSingleVideoError = false
        var sawDuplicate = false

        for line in lines {
            switch WatchlistURLNormalizer.normalize(line) {
            case .success(let target):
                if !existingIdentities.insert(target.canonicalIdentity).inserted {
                    sawDuplicate = true
                    continue
                }
                let entry = WatchlistEntry(
                    url: target.url,
                    sourceKind: target.sourceKind,
                    selection: settings.defaultSelection,
                    latestLimit: WatchlistEntry.defaultLatestLimit
                )
                watchlist.insert(entry, at: 0)
                addedEntries.append(entry)
            case .failure(.singleVideoNotSupported):
                sawSingleVideoError = true
            case .failure(.invalidURL):
                break
            }
        }

        if !addedEntries.isEmpty {
            bannerError = nil
            watchlistNotice = nil
            saveWatchlist()
            for entry in addedEntries {
                refreshWatchlistMetadata(entryID: entry.id)
            }
            return addedEntries.count
        }

        if sawDuplicate {
            bannerError = l10n.watchlistDuplicateError
        } else if sawSingleVideoError {
            bannerError = l10n.watchlistSingleVideoError
        } else {
            bannerError = l10n.watchlistInvalidURLError
        }
        return 0
    }

    public func submitWatchlistURLInput() {
        let added = addWatchlistEntries(from: watchlistURLInput)
        if added > 0 || bannerError == l10n.watchlistDuplicateError {
            watchlistURLInput = ""
        }
    }

    public func pasteWatchlistFromClipboard() {
        guard let text = NSPasteboard.general.string(forType: .string) else { return }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.contains("\n") {
            _ = addWatchlistEntries(from: trimmed)
        } else {
            watchlistURLInput = trimmed
        }
    }

    public func removeWatchlistEntry(entryID: UUID) {
        guard !isWatchlistBatchRunning else { return }
        watchlistTasks.removeValue(forKey: entryID)?.task.cancel()
        checkingWatchlistEntryIDs.remove(entryID)
        watchlist.removeAll { $0.id == entryID }
        saveWatchlist()
    }

    public func toggleWatchlistVideoQuality(entryID: UUID, quality: VideoQuality) {
        guard let idx = watchlist.firstIndex(where: { $0.id == entryID }),
              !isWatchlistEntryLocked(entryID)
        else { return }
        watchlist[idx].selection.toggleVideoQuality(quality)
        saveWatchlist()
    }

    public func toggleWatchlistAudio(entryID: UUID) {
        guard let idx = watchlist.firstIndex(where: { $0.id == entryID }),
              !isWatchlistEntryLocked(entryID)
        else { return }
        watchlist[idx].selection.toggleAudio()
        saveWatchlist()
    }

    public func setWatchlistLatestLimit(entryID: UUID, limit: Int) {
        guard let idx = watchlist.firstIndex(where: { $0.id == entryID }),
              !isWatchlistEntryLocked(entryID)
        else { return }
        watchlist[idx].latestLimit = WatchlistEntry.clampLatestLimit(limit)
        saveWatchlist()
    }

    public func clearWatchlistKnownVideos(entryID: UUID) {
        guard let idx = watchlist.firstIndex(where: { $0.id == entryID }),
              !isWatchlistEntryLocked(entryID)
        else { return }
        watchlist[idx].knownVideoIDs = []
        watchlist[idx].lastSyncSummary = nil
        saveWatchlist()
        watchlistNotice = nil
    }

    public func checkWatchlistEntry(entryID: UUID) {
        guard !isWatchlistEntryLocked(entryID),
              let entry = watchlist.first(where: { $0.id == entryID })
        else { return }

        let currentSettings = settings
        let activeQueueIdentities = currentActiveQueueIdentities()
        let token = UUID()
        checkingWatchlistEntryIDs.insert(entryID)
        bannerError = nil

        watchlistTasks[entryID]?.task.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.watchlistTasks[entryID]?.token == token {
                    self.checkingWatchlistEntryIDs.remove(entryID)
                    self.watchlistTasks[entryID] = nil
                }
            }
            if Task.isCancelled { return }

            let result = await self.watchlistService.checkForUpdates(
                entry: entry,
                settings: currentSettings,
                activeQueueIdentities: activeQueueIdentities
            )
            guard !Task.isCancelled, self.watchlistTasks[entryID]?.token == token else { return }

            let addedCount = self.applyWatchlistSyncResult(result)
            if result.ok {
                if addedCount > 0 {
                    self.watchlistNotice = WatchlistNotice(
                        message: self.l10n.watchlistNoticeAdded(count: addedCount),
                        addedToQueueCount: addedCount
                    )
                } else {
                    self.watchlistNotice = WatchlistNotice(
                        message: "\(result.updatedEntry.displayTitle): \(self.l10n.watchlistUpToDate)",
                        addedToQueueCount: 0
                    )
                }
            }
        }
        watchlistTasks[entryID] = TrackedInspectTask(token: token, task: task)
    }

    public func markWatchlistExistingAsArchived(entryID: UUID) {
        guard !isWatchlistEntryLocked(entryID),
              let entry = watchlist.first(where: { $0.id == entryID })
        else { return }

        let currentSettings = settings
        let token = UUID()
        checkingWatchlistEntryIDs.insert(entryID)
        bannerError = nil

        watchlistTasks[entryID]?.task.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.watchlistTasks[entryID]?.token == token {
                    self.checkingWatchlistEntryIDs.remove(entryID)
                    self.watchlistTasks[entryID] = nil
                }
            }
            if Task.isCancelled { return }

            let result = await self.watchlistService.markExistingAsArchived(
                entry: entry,
                settings: currentSettings
            )
            guard !Task.isCancelled, self.watchlistTasks[entryID]?.token == token else { return }

            _ = self.applyWatchlistSyncResult(result)
            if result.ok {
                let markedCount = result.updatedEntry.lastSyncSummary?.skippedCount ?? 0
                self.watchlistNotice = WatchlistNotice(
                    message: self.l10n.watchlistNoticeBaseline(
                        count: markedCount,
                        title: result.updatedEntry.displayTitle
                    ),
                    addedToQueueCount: 0
                )
            }
        }
        watchlistTasks[entryID] = TrackedInspectTask(token: token, task: task)
    }

    public func checkAllWatchlistEntries() {
        guard watchlistBatchTask == nil, !watchlist.isEmpty else { return }

        // Cancel any lingering per-row tasks before taking the batch lock.
        for tracked in watchlistTasks.values {
            tracked.task.cancel()
        }
        watchlistTasks.removeAll()
        checkingWatchlistEntryIDs.removeAll()

        let targetIDs = watchlist.map(\.id)
        let currentSettings = settings
        let token = UUID()
        let store = historyStore
        watchlistBatchCompleted = 0
        watchlistBatchTotal = targetIDs.count
        bannerError = nil
        watchlistNotice = nil

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.watchlistBatchTask?.token == token {
                    self.watchlistBatchTask = nil
                    self.watchlistBatchCompleted = 0
                    self.watchlistBatchTotal = 0
                    self.checkingWatchlistEntryIDs.removeAll()
                }
            }

            // Read history.jsonl once for the entire batch instead of once per tracked source.
            let preloadedHistory: [HistoryRecord] = await Task.detached(priority: .utility) {
                (try? store.readAll()) ?? []
            }.value
            guard !Task.isCancelled, self.watchlistBatchTask?.token == token else { return }

            var totalAdded = 0
            var failedCount = 0
            for (index, entryID) in targetIDs.enumerated() {
                if Task.isCancelled || self.watchlistBatchTask?.token != token { break }
                guard let entry = self.watchlist.first(where: { $0.id == entryID }) else {
                    self.watchlistBatchCompleted = index + 1
                    continue
                }

                // Space out multi-source checks gently when Account Protection Pacing is enabled.
                if index > 0 && currentSettings.gentlePacingEnabled {
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled || self.watchlistBatchTask?.token != token { break }
                }

                self.checkingWatchlistEntryIDs.insert(entryID)
                let result = await self.watchlistService.checkForUpdates(
                    entry: entry,
                    settings: currentSettings,
                    activeQueueIdentities: self.currentActiveQueueIdentities(),
                    preloadedHistory: preloadedHistory
                )
                self.checkingWatchlistEntryIDs.remove(entryID)

                if Task.isCancelled || self.watchlistBatchTask?.token != token { break }
                let added = self.applyWatchlistSyncResult(result)
                totalAdded += added
                if !result.ok {
                    failedCount += 1
                }
                self.watchlistBatchCompleted = index + 1
            }

            if !Task.isCancelled && self.watchlistBatchTask?.token == token {
                if failedCount > 0 {
                    self.watchlistNotice = WatchlistNotice(
                        message: self.l10n.watchlistNoticeBatchWithErrors(added: totalAdded, failed: failedCount),
                        addedToQueueCount: totalAdded,
                        isWarning: totalAdded == 0
                    )
                } else if totalAdded > 0 {
                    self.watchlistNotice = WatchlistNotice(
                        message: self.l10n.watchlistNoticeAdded(count: totalAdded),
                        addedToQueueCount: totalAdded
                    )
                } else {
                    self.watchlistNotice = WatchlistNotice(
                        message: self.l10n.watchlistNoticeAllUpToDate,
                        addedToQueueCount: 0
                    )
                }
            }
        }
        watchlistBatchTask = TrackedInspectTask(token: token, task: task)
    }

    public func cancelWatchlistChecks() {
        watchlistBatchTask?.task.cancel()
        watchlistBatchTask = nil
        watchlistBatchCompleted = 0
        watchlistBatchTotal = 0
        for tracked in watchlistTasks.values {
            tracked.task.cancel()
        }
        watchlistTasks.removeAll()
        checkingWatchlistEntryIDs.removeAll()
    }

    public func openWatchlistURL(_ urlString: String) {
        guard URLParser.isValidHTTPURL(urlString), let url = URL(string: urlString) else { return }
        NSWorkspace.shared.open(url)
    }

    // MARK: - In-App YouTube Search Actions

    public func performYouTubeSearch() {
        let trimmed = YtDlpCommandBuilder.sanitizeSearchQuery(searchQuery)
        guard !trimmed.isEmpty else { return }

        let limit = searchResultLimit
        let currentSettings = settings
        let token = UUID()
        searchTask?.task.cancel()
        isSearchingYouTube = true
        searchErrorCode = nil
        searchErrorMessage = nil
        searchNotice = nil

        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.searchTask?.token == token {
                    self.isSearchingYouTube = false
                    self.searchTask = nil
                }
            }
            if Task.isCancelled { return }

            do {
                let response = try await self.searchService.search(
                    query: trimmed,
                    limit: limit,
                    settings: currentSettings
                )
                guard !Task.isCancelled, self.searchTask?.token == token else { return }
                self.lastSearchQuery = response.query
                self.searchResults = response.results
            } catch let error as YouTubeSearchError {
                guard !Task.isCancelled, self.searchTask?.token == token, error != .cancelled else { return }
                self.searchErrorCode = error.errorCode
                self.searchErrorMessage = error.errorDescription
            } catch {
                guard !Task.isCancelled, self.searchTask?.token == token else { return }
                self.searchErrorCode = "search_failed"
                self.searchErrorMessage = error.localizedDescription
            }
        }
        searchTask = TrackedInspectTask(token: token, task: task)
    }

    public var canResetYouTubeSearch: Bool {
        !searchQuery.isEmpty
            || !searchResults.isEmpty
            || lastSearchQuery != nil
            || searchErrorMessage != nil
            || searchNotice != nil
            || isSearchingYouTube
    }

    public func cancelYouTubeSearch() {
        searchTask?.task.cancel()
        searchTask = nil
        isSearchingYouTube = false
    }

    public func resetYouTubeSearch() {
        cancelYouTubeSearch()
        searchQuery = ""
        searchResults = []
        lastSearchQuery = nil
        searchErrorCode = nil
        searchErrorMessage = nil
        searchNotice = nil
    }

    public func isSearchResultInQueue(_ result: YouTubeSearchResult) -> Bool {
        queue.contains {
            !$0.status.isTerminal && URLParser.canonicalIdentity(for: $0.url) == result.canonicalIdentity
        }
    }

    public func isSearchResultChannelInWatchlist(_ result: YouTubeSearchResult) -> Bool {
        guard let channelIdentity = result.channelCanonicalIdentity else { return false }
        return watchlist.contains { WatchlistURLNormalizer.canonicalIdentity(for: $0.url) == channelIdentity }
    }

    public func addSearchResultToQueue(_ result: YouTubeSearchResult) {
        guard !result.isLive, !isSearchResultInQueue(result) else { return }
        let item = result.toQueueItem(selection: settings.defaultSelection)
        queue.append(item)
        saveQueue()
        searchNotice = SearchNotice(
            message: l10n.searchAddedToQueueNotice(result.title),
            destinationTab: .queue
        )
    }

    public func addSearchResultChannelToWatchlist(_ result: YouTubeSearchResult) {
        guard let channelURL = result.channelURL,
              !isSearchResultChannelInWatchlist(result)
        else { return }
        let entry = WatchlistEntry(
            url: channelURL,
            title: result.channel,
            channel: result.channel,
            sourceKind: .channel,
            selection: settings.defaultSelection,
            latestLimit: WatchlistEntry.defaultLatestLimit
        )
        watchlist.insert(entry, at: 0)
        saveWatchlist()
        searchNotice = SearchNotice(
            message: l10n.searchAddedToWatchlistNotice(result.channel),
            destinationTab: .watchlist
        )
    }

    private func refreshWatchlistMetadata(entryID: UUID) {
        guard !isWatchlistBatchRunning,
              let entry = watchlist.first(where: { $0.id == entryID })
        else { return }
        let currentSettings = settings
        let token = UUID()
        watchlistTasks[entryID]?.task.cancel()
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.watchlistTasks[entryID]?.token == token {
                    self.watchlistTasks[entryID] = nil
                }
            }
            let refreshed = await self.watchlistService.refreshMetadata(for: entry, settings: currentSettings)
            guard !Task.isCancelled, self.watchlistTasks[entryID]?.token == token else { return }
            if let idx = self.watchlist.firstIndex(where: { $0.id == entryID }) {
                self.watchlist[idx].title = refreshed.title
                self.watchlist[idx].channel = refreshed.channel
                self.watchlist[idx].sourceKind = refreshed.sourceKind
                self.saveWatchlist()
            }
        }
        watchlistTasks[entryID] = TrackedInspectTask(token: token, task: task)
    }

    private func currentActiveQueueIdentities() -> Set<String> {
        Set(
            queue
                .filter { !$0.status.isTerminal }
                .map { URLParser.canonicalIdentity(for: $0.url) }
        )
    }

    private func applyWatchlistSyncResult(_ result: WatchlistSyncResult) -> Int {
        if let idx = watchlist.firstIndex(where: { $0.id == result.updatedEntry.id }) {
            // Preserve live user edits and merge baseline markers rather than overwriting with stale snapshots.
            var merged = result.updatedEntry
            merged.selection = watchlist[idx].selection
            merged.latestLimit = watchlist[idx].latestLimit
            if result.updatedEntry.lastSyncSummary?.action == .markedBaseline {
                merged.knownVideoIDs = WatchlistEntry.dedupeAndCapKnownIDs(
                    result.updatedEntry.knownVideoIDs + watchlist[idx].knownVideoIDs
                )
            } else {
                merged.knownVideoIDs = watchlist[idx].knownVideoIDs
            }
            watchlist[idx] = merged
            saveWatchlist()
        }

        guard !result.newQueueItems.isEmpty else { return 0 }
        var activeIdentities = currentActiveQueueIdentities()
        var added = 0
        for item in result.newQueueItems {
            let identity = URLParser.canonicalIdentity(for: item.url)
            guard activeIdentities.insert(identity).inserted else { continue }
            queue.append(item)
            added += 1
        }
        if added > 0 {
            saveQueue()
        }
        return added
    }

    private func abbreviateHomePath(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if path == home {
            return "~"
        }
        if path.hasPrefix(home + "/") {
            return "~/" + path.dropFirst(home.count + 1)
        }
        return path
    }

    private func requestNotificationAuthorizationIfBundled() {
        guard Bundle.main.bundleIdentifier != nil else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private func postBackgroundNotificationIfNeeded(title: String, status: ArchiveStatus) {
        guard settings.notifyOnBackgroundCompletion,
              Bundle.main.bundleIdentifier != nil,
              !NSApp.isActive
        else { return }

        guard status == .succeeded || status == .partial || status == .failed || status == .timedOut else {
            return
        }

        let content = UNMutableNotificationContent()
        switch status {
        case .succeeded:
            content.title = l10n.notifyCompleteTitle
            content.body = title
        case .partial:
            content.title = l10n.notifyPartialTitle
            content.body = l10n.notifyPartialBody(title)
        default:
            content.title = l10n.notifyFailedTitle
            content.body = title
        }
        content.sound = .default

        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }
}
