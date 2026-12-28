// Path: Sources/YTKUI/State/AppState.swift
// Brief: Observable application state bridging YTKCore services with SwiftUI views, caching, and safe task lifecycles.

import AppKit
import Foundation
import Observation
import SwiftUI
import UserNotifications
import YTKCore

public enum SidebarTab: String, CaseIterable, Identifiable {
    case queue = "Queue"
    case history = "History"

    public var id: String { rawValue }

    public var symbolName: String {
        switch self {
        case .queue: return "tray.and.arrow.down"
        case .history: return "clock.arrow.circlepath"
        }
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
    private let historyStore: HistoryStore
    private let binaryResolver: BinaryResolver
    private let updater: YtDlpUpdater
    private let appUpdateChecker: AppUpdateChecker
    private let coordinator: ArchiveCoordinator
    private var inspectTasks: [UUID: TrackedInspectTask] = [:]
    private var archiveTasks: [UUID: Task<Void, Never>] = [:]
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
        self.queue = queueStore.load()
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

    public var hasAnyActiveProcess: Bool {
        hasActiveDownloads || !inspectTasks.isEmpty || isTestingAuth || isInstallingUpdate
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
