// Path: Sources/YTKCore/Services/ArchiveCoordinator.swift
// Brief: Execute per-item archive plans with cancellation-safe bounded concurrency, throttled progress, and preset-scoped preflight.

import Foundation

public struct ItemExecutionOutcome: Sendable, Equatable {
    public let itemID: UUID
    public let status: ArchiveStatus
    public let variantResults: [ArchiveVariantResult]
    public let errorCode: String?
    public let errorMessage: String?

    public init(
        itemID: UUID,
        status: ArchiveStatus,
        variantResults: [ArchiveVariantResult],
        errorCode: String? = nil,
        errorMessage: String? = nil
    ) {
        self.itemID = itemID
        self.status = status
        self.variantResults = variantResults
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }
}

public struct AuthTestResult: Sendable, Equatable {
    public let ok: Bool
    public let message: String
    public let errorCode: String?
    public let verifiedTitle: String?
    public let sourceMode: CookieSourceMode?

    public init(
        ok: Bool,
        message: String,
        errorCode: String? = nil,
        verifiedTitle: String? = nil,
        sourceMode: CookieSourceMode? = nil
    ) {
        self.ok = ok
        self.message = message
        self.errorCode = errorCode
        self.verifiedTitle = verifiedTitle
        self.sourceMode = sourceMode
    }
}

public struct PreflightSummary: Sendable, Equatable {
    public let alreadyArchivedItemIDs: [UUID]
    public let existingPathsByItemID: [UUID: [String]]

    public var hasAlreadyArchivedItems: Bool {
        !alreadyArchivedItemIDs.isEmpty
    }
}

private struct SlotWaiter {
    let id: UUID
    let continuation: CheckedContinuation<Bool, Never>
}

private struct TrackedArchiveTask {
    let token: UUID
    let task: Task<ItemExecutionOutcome, Never>
}

/// Thread-safe progress coalescer limiting UI callbacks to ~8Hz per active download.
private final class ProgressThrottler: @unchecked Sendable {
    private let lock = NSLock()
    private let intervalSeconds: TimeInterval
    private var lastDispatchedAt: Date = .distantPast
    private var lastPreset: ArchivePreset?
    private var lastEmitted: DownloadProgress?

    init(intervalSeconds: TimeInterval = 0.12) {
        self.intervalSeconds = intervalSeconds
    }

    func shouldEmit(_ progress: DownloadProgress) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if lastEmitted == progress {
            return false
        }
        let now = Date()
        let presetChanged = lastPreset != progress.activePreset
        if presetChanged || now.timeIntervalSince(lastDispatchedAt) >= intervalSeconds {
            lastDispatchedAt = now
            lastPreset = progress.activePreset
            lastEmitted = progress
            return true
        }
        return false
    }
}

/// Coordinates inspection, preflight duplicate checks, and cancellation-safe bounded-concurrency archiving.
public actor ArchiveCoordinator {
    public static let authProbeURL = "https://www.youtube.com/watch?v=jNQXAC9IVRw"
    private static let maxUnpacedInspectConcurrency = 4
    private static let archiveMaxCapturedBytes = 256 * 1024

    private let appPaths: AppPaths
    private let binaryResolver: BinaryResolver
    private let processRunner: ProcessRunnerProtocol
    private let historyStore: HistoryStore
    private let presenceChecker: PresenceChecker
    private let inspector: YtDlpMetadataInspector

    private var activeTasks: [UUID: TrackedArchiveTask] = [:]
    private var maxConcurrent: Int = 2
    private var runningCount: Int = 0
    private var waiters: [SlotWaiter] = []

    private var inspectRunningCount: Int = 0
    private var inspectWaiters: [SlotWaiter] = []
    private var lastPacedInspectFinishedAt: Date?

    public init(
        appPaths: AppPaths = .live,
        binaryResolver: BinaryResolver = BinaryResolver(),
        processRunner: ProcessRunnerProtocol = POSIXProcessRunner(),
        historyStore: HistoryStore? = nil
    ) {
        self.appPaths = appPaths
        self.binaryResolver = binaryResolver
        self.processRunner = processRunner
        let resolvedHistory = historyStore ?? HistoryStore(fileURL: appPaths.historyFile)
        self.historyStore = resolvedHistory
        self.presenceChecker = PresenceChecker(historyStore: resolvedHistory)
        self.inspector = YtDlpMetadataInspector(processRunner: processRunner)
    }

    public func activeDownloadCount() -> Int {
        activeTasks.count
    }

    public nonisolated func terminateAllActiveProcessGroups(gracePeriodSeconds: TimeInterval = 1.5) {
        processRunner.terminateAllActiveProcessGroups(gracePeriodSeconds: gracePeriodSeconds)
    }

    public func testAuthentication(settings: AppSettings) async -> AuthTestResult {
        if settings.auth.mode == .appSession {
            guard FileManager.default.fileExists(atPath: appPaths.sessionCookiesFile.path) else {
                return AuthTestResult(
                    ok: false,
                    message: "Not signed in yet. Click \"Sign in to YouTube…\" first.",
                    errorCode: "not_signed_in",
                    sourceMode: .appSession
                )
            }
        } else if settings.auth.mode == .file {
            let trimmed = settings.auth.cookieFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return AuthTestResult(
                    ok: false,
                    message: "Select a Netscape cookies.txt file before testing.",
                    errorCode: "credentials_missing",
                    sourceMode: .file
                )
            }
            let expanded = (trimmed as NSString).expandingTildeInPath
            var isDir: ObjCBool = false
            guard FileManager.default.fileExists(atPath: expanded, isDirectory: &isDir), !isDir.boolValue else {
                return AuthTestResult(
                    ok: false,
                    message: "Cookie file not found at \(trimmed).",
                    errorCode: "credentials_missing",
                    sourceMode: .file
                )
            }
        }

        let toolchain = binaryResolver.resolveToolchain(settings: settings)
        do {
            let metadata = try await inspector.inspect(
                url: Self.authProbeURL,
                toolchain: toolchain,
                auth: settings.auth,
                appPaths: appPaths,
                timeoutSeconds: 30
            )
            let sourceLabel: String = {
                switch settings.auth.mode {
                case .none: return "Public (no cookies)"
                case .appSession: return "YouTube Login"
                case .browser: return settings.auth.browser.displayName
                case .file: return "cookies.txt"
                }
            }()
            return AuthTestResult(
                ok: true,
                message: "Success (\(sourceLabel)) — verified against \"\(metadata.title)\".",
                verifiedTitle: metadata.title,
                sourceMode: settings.auth.mode
            )
        } catch let error as MetadataInspectionError {
            return AuthTestResult(
                ok: false,
                message: error.errorDescription ?? "Authentication test failed.",
                errorCode: error.errorCode,
                sourceMode: settings.auth.mode
            )
        } catch {
            return AuthTestResult(
                ok: false,
                message: error.localizedDescription,
                errorCode: "unknown",
                sourceMode: settings.auth.mode
            )
        }
    }

    public func inspect(url: String, settings: AppSettings) async throws -> MediaMetadata {
        let limit = settings.gentlePacingEnabled ? 1 : Self.maxUnpacedInspectConcurrency
        let acquired = await acquireInspectSlot(limit: limit)
        guard acquired else {
            throw MetadataInspectionError.failed(code: "cancelled", message: "Inspection cancelled")
        }
        defer { releaseInspectSlot(limit: limit) }

        if settings.gentlePacingEnabled {
            if let lastFinished = lastPacedInspectFinishedAt {
                let elapsed = Date().timeIntervalSince(lastFinished)
                if elapsed < 1.0 {
                    try await Task.sleep(for: .milliseconds(Int((1.0 - elapsed) * 1000)))
                }
            }
        }
        if Task.isCancelled {
            throw MetadataInspectionError.failed(code: "cancelled", message: "Inspection cancelled")
        }
        defer {
            if settings.gentlePacingEnabled {
                lastPacedInspectFinishedAt = Date()
            }
        }

        let toolchain = binaryResolver.resolveToolchain(settings: settings)
        return try await inspector.inspect(
            url: url,
            toolchain: toolchain,
            auth: settings.auth,
            appPaths: appPaths
        )
    }

    public func preflight(items: [QueueItem]) -> PreflightSummary {
        // Read canonical history once per preflight call instead of O(items * presets) disk reads.
        let records = (try? historyStore.readAll()) ?? []
        var archivedIDs: [UUID] = []
        var pathsByID: [UUID: [String]] = [:]

        for item in items {
            var matchedPaths: [String] = []
            for preset in item.selection.selectedPresets {
                let check = presenceChecker.check(url: item.url, preset: preset, preloadedRecords: records)
                if check.isArchivedOnDisk {
                    matchedPaths.append(contentsOf: check.existingPaths)
                }
            }
            if !matchedPaths.isEmpty {
                archivedIDs.append(item.id)
                pathsByID[item.id] = matchedPaths
            }
        }
        return PreflightSummary(alreadyArchivedItemIDs: archivedIDs, existingPathsByItemID: pathsByID)
    }

    public func archiveItem(
        _ item: QueueItem,
        settings: AppSettings,
        replaceExisting: Bool,
        onProgress: @escaping @Sendable (UUID, DownloadProgress) -> Void
    ) async -> ItemExecutionOutcome {
        if Task.isCancelled {
            return ItemExecutionOutcome(
                itemID: item.id,
                status: .cancelled,
                variantResults: [],
                errorCode: "cancelled",
                errorMessage: "Cancelled before start"
            )
        }

        let newLimit = min(
            max(settings.effectiveMaxConcurrentDownloads, AppSettings.minConcurrency),
            AppSettings.maxConcurrency
        )
        maxConcurrent = newLimit
        wakeEligibleDownloadWaiters()

        let token = UUID()
        let task = Task<ItemExecutionOutcome, Never> {
            let acquired = await acquireDownloadSlot()
            guard acquired else {
                return ItemExecutionOutcome(
                    itemID: item.id,
                    status: .cancelled,
                    variantResults: [],
                    errorCode: "cancelled",
                    errorMessage: "Cancelled before start"
                )
            }
            defer { releaseDownloadSlot() }

            if Task.isCancelled {
                return ItemExecutionOutcome(
                    itemID: item.id,
                    status: .cancelled,
                    variantResults: [],
                    errorCode: "cancelled",
                    errorMessage: "Cancelled before start"
                )
            }

            return await self.executeItemVariants(
                item: item,
                settings: settings,
                replaceExisting: replaceExisting,
                onProgress: onProgress
            )
        }

        activeTasks[item.id] = TrackedArchiveTask(token: token, task: task)
        let outcome = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        if activeTasks[item.id]?.token == token {
            activeTasks[item.id] = nil
        }
        return outcome
    }

    public func cancelItem(_ itemID: UUID) {
        activeTasks[itemID]?.task.cancel()
    }

    public func cancelAll() {
        for tracked in activeTasks.values {
            tracked.task.cancel()
        }
    }

    // MARK: - Cancellation-safe slot management

    private func acquireDownloadSlot() async -> Bool {
        if Task.isCancelled { return false }
        if runningCount < maxConcurrent {
            runningCount += 1
            return true
        }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    waiters.append(SlotWaiter(id: waiterID, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelDownloadWaiter(id: waiterID) }
        }
    }

    private func cancelDownloadWaiter(id: UUID) {
        if let idx = waiters.firstIndex(where: { $0.id == id }) {
            let removed = waiters.remove(at: idx)
            removed.continuation.resume(returning: false)
        }
    }

    private func releaseDownloadSlot() {
        runningCount = max(0, runningCount - 1)
        wakeEligibleDownloadWaiters()
    }

    private func wakeEligibleDownloadWaiters() {
        while runningCount < maxConcurrent && !waiters.isEmpty {
            let next = waiters.removeFirst()
            runningCount += 1
            next.continuation.resume(returning: true)
        }
    }

    private func acquireInspectSlot(limit: Int) async -> Bool {
        if Task.isCancelled { return false }
        if inspectRunningCount < limit {
            inspectRunningCount += 1
            return true
        }
        let waiterID = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                if Task.isCancelled {
                    continuation.resume(returning: false)
                } else {
                    inspectWaiters.append(SlotWaiter(id: waiterID, continuation: continuation))
                }
            }
        } onCancel: {
            Task { await self.cancelInspectWaiter(id: waiterID) }
        }
    }

    private func cancelInspectWaiter(id: UUID) {
        if let idx = inspectWaiters.firstIndex(where: { $0.id == id }) {
            let removed = inspectWaiters.remove(at: idx)
            removed.continuation.resume(returning: false)
        }
    }

    private func releaseInspectSlot(limit: Int) {
        inspectRunningCount = max(0, inspectRunningCount - 1)
        while inspectRunningCount < limit && !inspectWaiters.isEmpty {
            let next = inspectWaiters.removeFirst()
            inspectRunningCount += 1
            next.continuation.resume(returning: true)
        }
    }

    // MARK: - Execution

    private func executeItemVariants(
        item: QueueItem,
        settings: AppSettings,
        replaceExisting: Bool,
        onProgress: @escaping @Sendable (UUID, DownloadProgress) -> Void
    ) async -> ItemExecutionOutcome {
        let jobID = UUID()

        guard URLParser.isValidHTTPURL(item.url) else {
            let now = Date()
            let failed = item.selection.selectedPresets.map { preset in
                ArchiveVariantResult(
                    preset: preset,
                    status: .failed,
                    errorCode: "invalid_url",
                    message: "Invalid HTTP(S) URL",
                    startedAt: now,
                    finishedAt: now
                )
            }
            return ItemExecutionOutcome(
                itemID: item.id,
                status: .failed,
                variantResults: failed,
                errorCode: "invalid_url",
                errorMessage: "Invalid HTTP(S) URL"
            )
        }

        let toolchain = binaryResolver.resolveToolchain(settings: settings)
        guard let ytDlp = toolchain.ytDlp else {
            let now = Date()
            let results = item.selection.selectedPresets.map { preset in
                ArchiveVariantResult(
                    preset: preset,
                    status: .failed,
                    errorCode: "downloader_not_found",
                    message: "yt-dlp binary is missing. Run scripts/fetch-binaries.sh or check Settings.",
                    startedAt: now,
                    finishedAt: now
                )
            }
            return ItemExecutionOutcome(
                itemID: item.id,
                status: .failed,
                variantResults: results,
                errorCode: "downloader_not_found",
                errorMessage: results.first?.message
            )
        }

        let preloadedHistory = (try? historyStore.readAll()) ?? []
        var variantResults: [ArchiveVariantResult] = []
        var historyRecords: [HistoryRecord] = []
        var wroteArchivalExtrasForRoots: Set<String> = []

        for preset in item.selection.selectedPresets {
            if Task.isCancelled {
                let now = Date()
                let cancelled = ArchiveVariantResult(
                    preset: preset,
                    status: .cancelled,
                    errorCode: "cancelled",
                    message: "Cancelled by user",
                    startedAt: now,
                    finishedAt: now
                )
                variantResults.append(cancelled)
                historyRecords.append(makeHistoryRecord(jobID: jobID, item: item, variant: cancelled))
                continue
            }

            let outputRootPath = settings.outputRoot(for: preset.mode).path
            let shouldIncludeArchival = preset.mode == .video
                && settings.archival.hasAnyEnabled
                && !wroteArchivalExtrasForRoots.contains(outputRootPath)

            let variantResult = await runSingleVariant(
                item: item,
                preset: preset,
                ytDlpURL: ytDlp.url,
                toolchain: toolchain,
                settings: settings,
                replaceExisting: replaceExisting,
                includeArchivalExtras: shouldIncludeArchival,
                preloadedHistory: preloadedHistory,
                onProgress: onProgress
            )
            if shouldIncludeArchival && (variantResult.status == .succeeded || variantResult.status == .partial) {
                wroteArchivalExtrasForRoots.insert(outputRootPath)
            }
            variantResults.append(variantResult)
            historyRecords.append(makeHistoryRecord(jobID: jobID, item: item, variant: variantResult))
        }

        try? historyStore.append(historyRecords)

        let aggregated = ParentStatusAggregator.aggregate(variantResults)
        let firstProblem = variantResults.first(where: { $0.errorMessageOrNil != nil })

        return ItemExecutionOutcome(
            itemID: item.id,
            status: aggregated,
            variantResults: variantResults,
            errorCode: firstProblem?.errorCode,
            errorMessage: firstProblem?.message
        )
    }

    private func runSingleVariant(
        item: QueueItem,
        preset: ArchivePreset,
        ytDlpURL: URL,
        toolchain: ResolvedToolchain,
        settings: AppSettings,
        replaceExisting: Bool,
        includeArchivalExtras: Bool,
        preloadedHistory: [HistoryRecord],
        onProgress: @escaping @Sendable (UUID, DownloadProgress) -> Void
    ) async -> ArchiveVariantResult {
        let startedAt = Date()
        let isPlaylist = item.metadata?.isPlaylist ?? false
        let presence = presenceChecker.check(url: item.url, preset: preset, preloadedRecords: preloadedHistory)

        if !replaceExisting && presence.isArchivedOnDisk && !isPlaylist {
            return ArchiveVariantResult(
                preset: preset,
                status: .skipped,
                outputPaths: presence.existingPaths,
                message: "Already archived on disk",
                startedAt: startedAt,
                finishedAt: Date()
            )
        }

        let outputRoot = settings.outputRoot(for: preset.mode)
        do {
            try FileManager.default.createDirectory(at: outputRoot, withIntermediateDirectories: true)
            try appPaths.ensureDirectoriesExist()
        } catch {
            return ArchiveVariantResult(
                preset: preset,
                status: .failed,
                errorCode: "output_directory_unavailable",
                message: "Cannot prepare output directory: \(error.localizedDescription)",
                startedAt: startedAt,
                finishedAt: Date()
            )
        }

        // Only pass --download-archive on playlists when prior outputs still exist on disk (prevents deleted-playlist lockout).
        let archiveFile: URL? = (isPlaylist && !replaceExisting && presence.isArchivedOnDisk)
            ? appPaths.archiveIndexFile(for: preset)
            : nil

        let plan = ArchiveExecutionPlan(
            url: item.url,
            preset: preset,
            isPlaylist: isPlaylist,
            outputRoot: outputRoot,
            archiveIndexFile: archiveFile,
            replaceExisting: replaceExisting,
            includeArchivalExtras: includeArchivalExtras,
            settings: settings,
            toolchain: toolchain
        )
        let args = YtDlpCommandBuilder.buildArchiveArguments(plan: plan, appPaths: appPaths)
        let request = ProcessRequest(
            executableURL: ytDlpURL,
            arguments: args,
            workingDirectory: outputRoot,
            timeoutSeconds: TimeInterval(settings.downloadTimeoutSeconds),
            maxCapturedBytes: Self.archiveMaxCapturedBytes
        )

        let itemID = item.id
        let throttler = ProgressThrottler()
        let eventAccumulator = IncrementalItemEventAccumulator()

        let execResult: ProcessExecutionResult
        do {
            execResult = try await processRunner.run(request) { line in
                eventAccumulator.consume(line: line.text)
                if line.stream == .stdout,
                   let progress = YtDlpProgressParser.parse(line: line.text, activePreset: preset),
                   throttler.shouldEmit(progress)
                {
                    onProgress(itemID, progress)
                }
            }
        } catch {
            return ArchiveVariantResult(
                preset: preset,
                status: .failed,
                errorCode: "launch_failed",
                message: error.localizedDescription,
                startedAt: startedAt,
                finishedAt: Date()
            )
        }

        let finishedAt = Date()

        if execResult.wasCancelled {
            return ArchiveVariantResult(
                preset: preset,
                status: .cancelled,
                errorCode: "cancelled",
                message: "Cancelled by user",
                startedAt: startedAt,
                finishedAt: finishedAt
            )
        }

        if execResult.didTimeOut {
            return ArchiveVariantResult(
                preset: preset,
                status: .timedOut,
                errorCode: "timeout",
                message: "Download timed out after \(settings.downloadTimeoutSeconds)s",
                startedAt: startedAt,
                finishedAt: finishedAt
            )
        }

        let streamed = eventAccumulator.finish()
        // Fallback to parsing stdout when FakeProcessRunner returns buffered stdout without invoking onLine.
        let events = (streamed.events.started.isEmpty && streamed.events.completed.isEmpty)
            ? YtDlpItemEventParser.parse(stdout: execResult.stdout)
            : streamed.events
        let sawArchiveSkip = streamed.sawArchiveSkip
            || YtDlpDiagnosticClassifier.isArchiveSkipped(stdout: execResult.stdout, stderr: execResult.stderr)

        let candidatePaths = events.completed.map(\.filepath)
        let validOutputs = OutputFileValidator.existingNonEmptyFiles(from: candidatePaths)

        if sawArchiveSkip && validOutputs.isEmpty && events.missingCompletions.isEmpty && execResult.exitCode == 0 {
            return ArchiveVariantResult(
                preset: preset,
                status: .skipped,
                message: "Already recorded in archive",
                startedAt: startedAt,
                finishedAt: finishedAt
            )
        }

        if !validOutputs.isEmpty && (!events.missingCompletions.isEmpty || execResult.exitCode != 0) {
            let diag = YtDlpDiagnosticClassifier.classifyFailure(
                stderr: execResult.stderr,
                stdout: execResult.stdout,
                exitCode: execResult.exitCode
            )
            // Preserve authentication_required on partial playlists so users still get the Auth Settings CTA.
            let code = diag.errorCode == "authentication_required"
                ? "authentication_required"
                : ((isPlaylist || !events.missingCompletions.isEmpty) ? "partial_playlist_failure" : diag.errorCode)
            return ArchiveVariantResult(
                preset: preset,
                status: .partial,
                outputPaths: validOutputs,
                errorCode: code,
                message: events.missingCompletions.isEmpty
                    ? diag.message
                    : "\(events.missingCompletions.count) item(s) failed in playlist",
                failedItems: events.missingCompletions,
                startedAt: startedAt,
                finishedAt: finishedAt
            )
        }

        if execResult.exitCode == 0 {
            guard !validOutputs.isEmpty else {
                return ArchiveVariantResult(
                    preset: preset,
                    status: .failed,
                    errorCode: "output_validation_failed",
                    message: "Download finished without a non-empty output file on disk.",
                    startedAt: startedAt,
                    finishedAt: finishedAt
                )
            }
            return ArchiveVariantResult(
                preset: preset,
                status: .succeeded,
                outputPaths: validOutputs,
                startedAt: startedAt,
                finishedAt: finishedAt
            )
        }

        let diag = YtDlpDiagnosticClassifier.classifyFailure(
            stderr: execResult.stderr,
            stdout: execResult.stdout,
            exitCode: execResult.exitCode
        )
        return ArchiveVariantResult(
            preset: preset,
            status: .failed,
            errorCode: diag.errorCode,
            message: diag.message,
            failedItems: events.missingCompletions,
            startedAt: startedAt,
            finishedAt: finishedAt
        )
    }

    private func makeHistoryRecord(
        jobID: UUID,
        item: QueueItem,
        variant: ArchiveVariantResult
    ) -> HistoryRecord {
        HistoryRecord(
            jobID: jobID,
            itemID: item.id,
            variantID: variant.variantID,
            url: item.url,
            title: item.metadata?.title ?? item.displayTitle,
            channel: item.metadata?.channel ?? "Unknown Channel",
            playlistTitle: item.metadata?.playlistTitle,
            mode: variant.mode,
            preset: variant.preset,
            status: variant.status,
            errorCode: variant.errorCode,
            message: variant.message,
            outputPaths: variant.outputPaths,
            startedAt: variant.startedAt,
            finishedAt: variant.finishedAt
        )
    }
}

private extension ArchiveVariantResult {
    var errorMessageOrNil: String? {
        guard status != .succeeded && status != .skipped else { return nil }
        return message
    }
}
