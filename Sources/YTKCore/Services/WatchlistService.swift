// Path: Sources/YTKCore/Services/WatchlistService.swift
// Brief: Fetch bounded channel/playlist feeds via yt-dlp and compute incremental Watchlist updates or baseline snapshots.

import Foundation

public struct WatchlistSyncResult: Sendable, Equatable {
    public let updatedEntry: WatchlistEntry
    public let newQueueItems: [QueueItem]
    public let errorCode: String?
    public let errorMessage: String?

    public init(
        updatedEntry: WatchlistEntry,
        newQueueItems: [QueueItem] = [],
        errorCode: String? = nil,
        errorMessage: String? = nil
    ) {
        self.updatedEntry = updatedEntry
        self.newQueueItems = newQueueItems
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }

    public var ok: Bool {
        errorCode == nil && errorMessage == nil
    }
}

public enum WatchlistFeedParser {
    private static let unavailableTitles: Set<String> = [
        "[deleted video]",
        "[private video]",
    ]

    public static func decodeFeed(from stdout: String, fallbackURL: String) throws -> WatchlistFeed {
        guard let raw = YtDlpJSONExtractor.extractTopLevelObject(from: stdout) else {
            throw MetadataInspectionError.failed(
                code: "invalid_metadata",
                message: "Unable to decode feed JSON from yt-dlp"
            )
        }

        let rawTitle = (raw["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let feedTitle = rawTitle.isEmpty ? fallbackURL : rawTitle

        let channelCandidates = [
            raw["channel"] as? String,
            raw["playlist_channel"] as? String,
            raw["uploader"] as? String,
            raw["playlist_uploader"] as? String,
        ]
        let feedChannel = channelCandidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })

        let sourceKind: WatchlistSourceKind = {
            if case .success(let normalized) = WatchlistURLNormalizer.normalize(fallbackURL) {
                return normalized.sourceKind
            }
            let extractor = ((raw["extractor"] as? String) ?? (raw["extractor_key"] as? String) ?? "").lowercased()
            if extractor.contains("tab") || extractor.contains("channel") {
                return .channel
            }
            return .playlist
        }()

        let isYouTubeFeed = isYouTubeContext(raw: raw, fallbackURL: fallbackURL)
        var seenIdentities: Set<String> = []
        var videos: [WatchlistDiscoveredVideo] = []
        collectVideos(
            from: raw["entries"] as? [Any] ?? [],
            feedChannel: feedChannel,
            isYouTubeFeed: isYouTubeFeed,
            seenIdentities: &seenIdentities,
            into: &videos
        )

        return WatchlistFeed(
            title: feedTitle,
            channel: feedChannel,
            sourceKind: sourceKind,
            videos: videos
        )
    }

    private static func collectVideos(
        from entries: [Any],
        feedChannel: String?,
        isYouTubeFeed: Bool,
        seenIdentities: inout Set<String>,
        into videos: inout [WatchlistDiscoveredVideo]
    ) {
        for element in entries {
            guard let item = element as? [String: Any] else { continue }
            let itemType = (item["_type"] as? String)?.lowercased()
            if let nested = item["entries"] as? [Any], !nested.isEmpty {
                collectVideos(
                    from: nested,
                    feedChannel: feedChannel,
                    isYouTubeFeed: isYouTubeFeed,
                    seenIdentities: &seenIdentities,
                    into: &videos
                )
                continue
            }
            if itemType == "playlist" {
                continue
            }

            let rawTitle = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if unavailableTitles.contains(rawTitle.lowercased()) {
                continue
            }

            guard let resolvedURL = resolveSingleVideoURL(from: item, isYouTubeFeed: isYouTubeFeed) else {
                continue
            }
            let canonical = URLParser.canonicalIdentity(for: resolvedURL)
            guard seenIdentities.insert(canonical).inserted else { continue }

            let rawID = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = (rawID?.isEmpty == false) ? rawID! : canonical
            let title = rawTitle.isEmpty ? resolvedURL : rawTitle

            let itemChannelCandidates = [
                item["channel"] as? String,
                item["uploader"] as? String,
                feedChannel,
            ]
            let channel = itemChannelCandidates
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? "Unknown Channel"

            let durationSeconds: Double? = {
                if let d = item["duration"] as? Double { return d }
                if let i = item["duration"] as? Int { return Double(i) }
                return nil
            }()

            let thumbnailURL = (item["thumbnail"] as? String)
                ?? ((item["thumbnails"] as? [[String: Any]])?.last?["url"] as? String)

            videos.append(
                WatchlistDiscoveredVideo(
                    id: id,
                    url: resolvedURL,
                    canonicalIdentity: canonical,
                    title: title,
                    channel: channel,
                    durationSeconds: durationSeconds,
                    thumbnailURL: thumbnailURL
                )
            )
        }
    }

    private static func resolveSingleVideoURL(from item: [String: Any], isYouTubeFeed: Bool) -> String? {
        let ieKey = (item["ie_key"] as? String)?.lowercased() ?? ""
        let rawID = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidateURLs = [
            item["webpage_url"] as? String,
            item["url"] as? String,
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        for candidate in candidateURLs {
            if URLParser.isValidHTTPURL(candidate) {
                return stripYouTubePlaylistParams(from: candidate)
            }
            // yt-dlp --flat-playlist frequently puts a bare YouTube video ID in the "url" field.
            if (ieKey == "youtube" || isYouTubeFeed), YtDlpJSONExtractor.isLikelyYouTubeID(candidate) {
                return "https://www.youtube.com/watch?v=\(candidate)"
            }
        }

        if let rawID, (ieKey == "youtube" || isYouTubeFeed), YtDlpJSONExtractor.isLikelyYouTubeID(rawID) {
            return "https://www.youtube.com/watch?v=\(rawID)"
        }
        return nil
    }

    /// Ensure discovered videos enqueue as standalone single-video URLs rather than re-expanding a playlist.
    private static func stripYouTubePlaylistParams(from urlString: String) -> String {
        guard var components = URLComponents(string: urlString),
              let host = components.host?.lowercased()
        else {
            return urlString
        }

        if host == "youtu.be" || host == "www.youtu.be" {
            let videoID = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !videoID.isEmpty {
                return "https://www.youtube.com/watch?v=\(videoID)"
            }
        }

        if host == "youtube.com" || host == "www.youtube.com" || host == "m.youtube.com" || host == "music.youtube.com" {
            let segments = components.path.split(separator: "/").map(String.init)
            if segments.count >= 2 && segments[0].lowercased() == "shorts" && !segments[1].isEmpty {
                return "https://www.youtube.com/watch?v=\(segments[1])"
            }
            if let videoID = components.queryItems?.first(where: { $0.name == "v" && !($0.value?.isEmpty ?? true) })?.value {
                return "https://www.youtube.com/watch?v=\(videoID)"
            }
            components.host = "www.youtube.com"
            components.scheme = "https"
            return components.string ?? urlString
        }

        return urlString
    }

    private static func isYouTubeContext(raw: [String: Any], fallbackURL: String) -> Bool {
        let extractor = ((raw["extractor"] as? String) ?? (raw["extractor_key"] as? String) ?? "").lowercased()
        if extractor.contains("youtube") {
            return true
        }
        let lowerURL = fallbackURL.lowercased()
        return lowerURL.contains("youtube.com") || lowerURL.contains("youtu.be")
    }
}

public struct WatchlistService: Sendable {
    public static let minScanWindow = 50

    private let appPaths: AppPaths
    private let binaryResolver: BinaryResolver
    private let processRunner: ProcessRunnerProtocol
    private let historyStore: HistoryStore

    public init(
        appPaths: AppPaths = .live,
        binaryResolver: BinaryResolver = BinaryResolver(),
        processRunner: ProcessRunnerProtocol = POSIXProcessRunner(),
        historyStore: HistoryStore? = nil
    ) {
        self.appPaths = appPaths
        self.binaryResolver = binaryResolver
        self.processRunner = processRunner
        self.historyStore = historyStore ?? HistoryStore(fileURL: appPaths.historyFile)
    }

    /// Use an identical bounded scan window for both Check and Mark Existing so baseline marking guarantees zero false positives.
    public static func scanWindow(for latestLimit: Int) -> Int {
        max(WatchlistEntry.clampLatestLimit(latestLimit), minScanWindow)
    }

    /// Lightweight title/channel lookup on add (fetches at most 1 item, never enqueues or marks baseline).
    public func refreshMetadata(
        for entry: WatchlistEntry,
        settings: AppSettings,
        timeoutSeconds: TimeInterval = 30
    ) async -> WatchlistEntry {
        do {
            let feed = try await fetchFeed(
                url: entry.url,
                maxItems: 1,
                settings: settings,
                timeoutSeconds: timeoutSeconds
            )
            var updated = entry
            if !feed.title.isEmpty && feed.title != entry.url {
                updated.title = feed.title
            }
            if let channel = feed.channel, !channel.isEmpty {
                updated.channel = channel
            }
            updated.sourceKind = feed.sourceKind
            return updated
        } catch {
            return entry
        }
    }

    public func checkForUpdates(
        entry: WatchlistEntry,
        settings: AppSettings,
        activeQueueIdentities: Set<String> = [],
        preloadedHistory: [HistoryRecord]? = nil,
        timeoutSeconds: TimeInterval = 45
    ) async -> WatchlistSyncResult {
        let now = Date()
        do {
            let feed = try await fetchFeed(
                url: entry.url,
                maxItems: Self.scanWindow(for: entry.latestLimit),
                settings: settings,
                timeoutSeconds: timeoutSeconds
            )
            let history = preloadedHistory ?? ((try? historyStore.readAll()) ?? [])
            let succeededPresetsByIdentity = buildSucceededPresetsMap(from: history)
            let requiredPresets = Set(entry.selection.selectedPresets)
            let knownSet = Set(entry.knownVideoIDs.map { URLParser.canonicalIdentity(for: $0) })

            var skippedCount = 0
            var unseenCandidates: [WatchlistDiscoveredVideo] = []

            for video in feed.videos {
                let identity = video.canonicalIdentity
                if knownSet.contains(identity) || activeQueueIdentities.contains(identity) {
                    skippedCount += 1
                    continue
                }
                if let archivedPresets = succeededPresetsByIdentity[identity],
                   !requiredPresets.isEmpty,
                   requiredPresets.isSubset(of: archivedPresets)
                {
                    skippedCount += 1
                    continue
                }
                unseenCandidates.append(video)
            }

            let limit = entry.clampedLatestLimit
            let selected = Array(unseenCandidates.prefix(limit))
            let cappedRemaining = max(0, unseenCandidates.count - selected.count)

            let newItems = selected.map { video in
                QueueItem(
                    url: video.url,
                    metadata: MediaMetadata(
                        title: video.title,
                        channel: video.channel,
                        author: video.channel,
                        playlistTitle: nil,
                        playlistItemCount: nil,
                        durationSeconds: video.durationSeconds,
                        webpageURL: video.url,
                        thumbnailURL: video.thumbnailURL
                    ),
                    selection: entry.selection,
                    status: .queued
                )
            }

            var updated = entry
            if !feed.title.isEmpty && feed.title != entry.url {
                updated.title = feed.title
            }
            if let channel = feed.channel, !channel.isEmpty {
                updated.channel = channel
            }
            updated.sourceKind = feed.sourceKind
            updated.lastCheckedAt = now
            // Do not mark videos as permanently skipped merely on enqueue; Queue and History handle active/downloaded dedupe,
            // so removing an undownloaded video from Queue still lets a later check re-add it.
            updated.lastSyncSummary = WatchlistSyncSummary(
                checkedAt: now,
                action: .checked,
                newCount: selected.count,
                skippedCount: skippedCount,
                cappedRemainingCount: cappedRemaining
            )
            return WatchlistSyncResult(updatedEntry: updated, newQueueItems: newItems)
        } catch let error as MetadataInspectionError {
            var updated = entry
            updated.lastCheckedAt = now
            updated.lastSyncSummary = WatchlistSyncSummary(
                checkedAt: now,
                action: .checked,
                errorCode: error.errorCode,
                errorMessage: error.errorDescription
            )
            return WatchlistSyncResult(
                updatedEntry: updated,
                errorCode: error.errorCode,
                errorMessage: error.errorDescription
            )
        } catch {
            var updated = entry
            updated.lastCheckedAt = now
            updated.lastSyncSummary = WatchlistSyncSummary(
                checkedAt: now,
                action: .checked,
                errorCode: "watchlist_check_failed",
                errorMessage: error.localizedDescription
            )
            return WatchlistSyncResult(
                updatedEntry: updated,
                errorCode: "watchlist_check_failed",
                errorMessage: error.localizedDescription
            )
        }
    }

    public func markExistingAsArchived(
        entry: WatchlistEntry,
        settings: AppSettings,
        timeoutSeconds: TimeInterval = 45
    ) async -> WatchlistSyncResult {
        let now = Date()
        do {
            let feed = try await fetchFeed(
                url: entry.url,
                maxItems: Self.scanWindow(for: entry.latestLimit),
                settings: settings,
                timeoutSeconds: timeoutSeconds
            )

            var updated = entry
            if !feed.title.isEmpty && feed.title != entry.url {
                updated.title = feed.title
            }
            if let channel = feed.channel, !channel.isEmpty {
                updated.channel = channel
            }
            updated.sourceKind = feed.sourceKind
            updated.lastCheckedAt = now
            updated.recordKnownVideoIDs(feed.videos.map(\.canonicalIdentity))
            updated.lastSyncSummary = WatchlistSyncSummary(
                checkedAt: now,
                action: .markedBaseline,
                newCount: 0,
                skippedCount: feed.videos.count,
                cappedRemainingCount: 0
            )
            return WatchlistSyncResult(updatedEntry: updated, newQueueItems: [])
        } catch let error as MetadataInspectionError {
            var updated = entry
            updated.lastCheckedAt = now
            updated.lastSyncSummary = WatchlistSyncSummary(
                checkedAt: now,
                action: .markedBaseline,
                errorCode: error.errorCode,
                errorMessage: error.errorDescription
            )
            return WatchlistSyncResult(
                updatedEntry: updated,
                errorCode: error.errorCode,
                errorMessage: error.errorDescription
            )
        } catch {
            var updated = entry
            updated.lastCheckedAt = now
            updated.lastSyncSummary = WatchlistSyncSummary(
                checkedAt: now,
                action: .markedBaseline,
                errorCode: "watchlist_baseline_failed",
                errorMessage: error.localizedDescription
            )
            return WatchlistSyncResult(
                updatedEntry: updated,
                errorCode: "watchlist_baseline_failed",
                errorMessage: error.localizedDescription
            )
        }
    }

    private func fetchFeed(
        url: String,
        maxItems: Int,
        settings: AppSettings,
        timeoutSeconds: TimeInterval
    ) async throws -> WatchlistFeed {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URLParser.isValidHTTPURL(trimmed) else {
            throw MetadataInspectionError.invalidURL(trimmed)
        }
        let toolchain = binaryResolver.resolveToolchain(settings: settings)
        guard let ytDlp = toolchain.ytDlp else {
            throw MetadataInspectionError.downloaderMissing
        }

        let args = YtDlpCommandBuilder.buildWatchlistFetchArguments(
            url: trimmed,
            maxItems: maxItems,
            auth: settings.auth,
            toolchain: toolchain,
            appPaths: appPaths
        )
        let request = ProcessRequest(
            executableURL: ytDlp.url,
            arguments: args,
            timeoutSeconds: timeoutSeconds
        )

        let result: ProcessExecutionResult
        do {
            result = try await processRunner.run(request)
        } catch {
            throw MetadataInspectionError.failed(code: "launch_failed", message: error.localizedDescription)
        }

        if result.wasCancelled {
            throw MetadataInspectionError.failed(code: "cancelled", message: "Watchlist check cancelled")
        }
        if result.didTimeOut {
            throw MetadataInspectionError.failed(code: "timeout", message: "Watchlist check timed out")
        }
        guard result.exitCode == 0 else {
            let diag = YtDlpDiagnosticClassifier.classifyFailure(
                stderr: result.stderr,
                stdout: result.stdout,
                exitCode: result.exitCode
            )
            throw MetadataInspectionError.failed(code: diag.errorCode, message: diag.message)
        }

        return try WatchlistFeedParser.decodeFeed(from: result.stdout, fallbackURL: trimmed)
    }

    private func buildSucceededPresetsMap(from history: [HistoryRecord]) -> [String: Set<ArchivePreset>] {
        var map: [String: Set<ArchivePreset>] = [:]
        for record in history where record.status == .succeeded {
            let identity = URLParser.canonicalIdentity(for: record.url)
            map[identity, default: []].insert(record.preset)
        }
        return map
    }
}
