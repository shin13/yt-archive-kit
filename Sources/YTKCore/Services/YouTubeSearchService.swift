// Path: Sources/YTKCore/Services/YouTubeSearchService.swift
// Brief: Search YouTube locally via bundled yt-dlp (ytsearchN:) without an API key and decode video + channel results.

import Foundation

public struct YouTubeSearchResult: Sendable, Equatable, Identifiable {
    public let id: String
    public let title: String
    public let url: String
    public let canonicalIdentity: String
    public let channel: String
    public let channelURL: String?
    public let channelCanonicalIdentity: String?
    public let durationSeconds: Double?
    public let viewCount: Int?
    public let thumbnailURL: String?
    public let isLive: Bool

    public init(
        id: String,
        title: String,
        url: String,
        canonicalIdentity: String? = nil,
        channel: String,
        channelURL: String? = nil,
        channelCanonicalIdentity: String? = nil,
        durationSeconds: Double? = nil,
        viewCount: Int? = nil,
        thumbnailURL: String? = nil,
        isLive: Bool = false
    ) {
        self.id = id
        self.title = title
        self.url = url
        self.canonicalIdentity = canonicalIdentity ?? URLParser.canonicalIdentity(for: url)
        self.channel = channel
        self.channelURL = channelURL
        self.channelCanonicalIdentity = channelCanonicalIdentity
            ?? channelURL.map { WatchlistURLNormalizer.canonicalIdentity(for: $0) }
        self.durationSeconds = durationSeconds
        self.viewCount = viewCount
        self.thumbnailURL = thumbnailURL
        self.isLive = isLive
    }

    public func toQueueItem(selection: VariantSelection) -> QueueItem {
        QueueItem(
            url: url,
            metadata: MediaMetadata(
                title: title,
                channel: channel,
                author: channel,
                playlistTitle: nil,
                playlistItemCount: nil,
                durationSeconds: durationSeconds,
                webpageURL: url,
                thumbnailURL: thumbnailURL
            ),
            selection: selection,
            status: .queued
        )
    }
}

public struct YouTubeSearchResponse: Sendable, Equatable {
    public let query: String
    public let results: [YouTubeSearchResult]

    public init(query: String, results: [YouTubeSearchResult]) {
        self.query = query
        self.results = results
    }
}

public enum YouTubeSearchError: Error, Sendable, Equatable, LocalizedError {
    case emptyQuery
    case downloaderMissing
    case cancelled
    case failed(code: String, message: String)

    public var errorCode: String {
        switch self {
        case .emptyQuery: return "empty_query"
        case .downloaderMissing: return "downloader_not_found"
        case .cancelled: return "cancelled"
        case .failed(let code, _): return code
        }
    }

    public var errorDescription: String? {
        switch self {
        case .emptyQuery:
            return "Enter a search keyword first."
        case .downloaderMissing:
            return "yt-dlp binary is not available. Run scripts/fetch-binaries.sh or configure it in Settings."
        case .cancelled:
            return "Search cancelled."
        case .failed(_, let message):
            return message
        }
    }
}

public enum YouTubeSearchParser {
    private static let unavailableTitles: Set<String> = [
        "[deleted video]",
        "[private video]",
    ]

    public static func decodeResults(from stdout: String, query: String) throws -> YouTubeSearchResponse {
        guard let raw = YtDlpJSONExtractor.extractTopLevelObject(from: stdout) else {
            throw YouTubeSearchError.failed(
                code: "invalid_search_response",
                message: "Unable to decode search results from yt-dlp."
            )
        }

        let entries = raw["entries"] as? [Any] ?? []
        var seen: Set<String> = []
        var results: [YouTubeSearchResult] = []

        for element in entries {
            guard let item = element as? [String: Any] else { continue }
            // Skip playlists, channel tabs, and non-video entries so search results only enqueue standalone videos.
            let itemType = (item["_type"] as? String)?.lowercased()
            let ieKey = (item["ie_key"] as? String)?.lowercased() ?? ""
            if itemType == "playlist" || item["entries"] != nil || ieKey == "youtubetab" {
                continue
            }

            let rawTitle = (item["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if unavailableTitles.contains(rawTitle.lowercased()) {
                continue
            }

            guard let videoURL = resolveVideoURL(from: item) else { continue }
            let canonical = URLParser.canonicalIdentity(for: videoURL)
            guard seen.insert(canonical).inserted else { continue }

            let rawID = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = (rawID?.isEmpty == false) ? rawID! : canonical
            let title = rawTitle.isEmpty ? videoURL : rawTitle

            let channelCandidates = [
                item["channel"] as? String,
                item["uploader"] as? String,
            ]
            let channel = channelCandidates
                .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .first(where: { !$0.isEmpty }) ?? "Unknown Channel"

            let normalizedChannel = resolveNormalizedChannel(from: item)

            let durationSeconds: Double? = {
                if let d = item["duration"] as? Double { return d }
                if let i = item["duration"] as? Int { return Double(i) }
                return nil
            }()

            let viewCount: Int? = {
                if let i = item["view_count"] as? Int { return i }
                if let d = item["view_count"] as? Double { return Int(d) }
                return nil
            }()

            let thumbnailURL = (item["thumbnail"] as? String)
                ?? ((item["thumbnails"] as? [[String: Any]])?.last?["url"] as? String)

            let liveStatus = (item["live_status"] as? String)?.lowercased()
            let isLive = (liveStatus == "is_live")

            results.append(
                YouTubeSearchResult(
                    id: id,
                    title: title,
                    url: videoURL,
                    canonicalIdentity: canonical,
                    channel: channel,
                    channelURL: normalizedChannel?.url,
                    channelCanonicalIdentity: normalizedChannel?.canonicalIdentity,
                    durationSeconds: durationSeconds,
                    viewCount: viewCount,
                    thumbnailURL: thumbnailURL,
                    isLive: isLive
                )
            )
        }

        return YouTubeSearchResponse(query: query, results: results)
    }

    private static func resolveVideoURL(from item: [String: Any]) -> String? {
        let candidates = [
            item["webpage_url"] as? String,
            item["url"] as? String,
        ].compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }

        var sawExplicitHTTPURL = false
        for candidate in candidates {
            if URLParser.isValidHTTPURL(candidate) {
                sawExplicitHTTPURL = true
                if let singleVideoURL = standaloneYouTubeVideoURL(from: candidate) {
                    return singleVideoURL
                }
                continue
            }
            if YtDlpJSONExtractor.isLikelyYouTubeID(candidate) {
                return "https://www.youtube.com/watch?v=\(candidate)"
            }
        }

        // If yt-dlp supplied an explicit non-video URL (e.g. a channel or playlist), never fabricate a watch?v= URL from its id.
        if sawExplicitHTTPURL {
            return nil
        }

        if let rawID = (item["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           YtDlpJSONExtractor.isLikelyYouTubeID(rawID)
        {
            return "https://www.youtube.com/watch?v=\(rawID)"
        }
        return nil
    }

    /// Only accept standalone YouTube video/Shorts URLs (rejecting channel or playlist URLs returned in search feeds).
    private static func standaloneYouTubeVideoURL(from rawURL: String) -> String? {
        guard let components = URLComponents(string: rawURL),
              let host = components.host?.lowercased()
        else { return nil }

        if host == "youtu.be" || host == "www.youtu.be" {
            let videoID = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !videoID.isEmpty, YtDlpJSONExtractor.isLikelyYouTubeID(videoID) else { return nil }
            return "https://www.youtube.com/watch?v=\(videoID)"
        }

        if NetscapeCookieFormatter.isYouTubeHost(host) {
            let segments = components.path.split(separator: "/").map(String.init)
            if segments.count >= 2 && segments[0].lowercased() == "shorts" && YtDlpJSONExtractor.isLikelyYouTubeID(segments[1]) {
                return "https://www.youtube.com/watch?v=\(segments[1])"
            }
            if let videoID = components.queryItems?.first(where: { $0.name == "v" })?.value,
               YtDlpJSONExtractor.isLikelyYouTubeID(videoID)
            {
                return "https://www.youtube.com/watch?v=\(videoID)"
            }
            return nil
        }

        return nil
    }

    private static func resolveNormalizedChannel(from item: [String: Any]) -> NormalizedWatchlistTarget? {
        var candidates: [String] = []
        if let uploaderURL = (item["uploader_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !uploaderURL.isEmpty
        {
            candidates.append(uploaderURL)
        }
        if let channelURL = (item["channel_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !channelURL.isEmpty
        {
            candidates.append(channelURL)
        }
        if let channelID = (item["channel_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !channelID.isEmpty,
           YtDlpJSONExtractor.isLikelyYouTubeID(channelID)
        {
            candidates.append("https://www.youtube.com/channel/\(channelID)")
        }

        for candidate in candidates {
            if case .success(let target) = WatchlistURLNormalizer.normalize(candidate),
               target.sourceKind == .channel
            {
                return target
            }
        }
        return nil
    }
}

public struct YouTubeSearchService: Sendable {
    public static let defaultLimit = 10
    public static let minLimit = 1
    public static let maxLimit = 25

    private let appPaths: AppPaths
    private let binaryResolver: BinaryResolver
    private let processRunner: ProcessRunnerProtocol

    public init(
        appPaths: AppPaths = .live,
        binaryResolver: BinaryResolver = BinaryResolver(),
        processRunner: ProcessRunnerProtocol = POSIXProcessRunner()
    ) {
        self.appPaths = appPaths
        self.binaryResolver = binaryResolver
        self.processRunner = processRunner
    }

    public func search(
        query: String,
        limit: Int = YouTubeSearchService.defaultLimit,
        settings: AppSettings,
        timeoutSeconds: TimeInterval = 30
    ) async throws -> YouTubeSearchResponse {
        let sanitized = YtDlpCommandBuilder.sanitizeSearchQuery(query)
        guard !sanitized.isEmpty else {
            throw YouTubeSearchError.emptyQuery
        }

        let toolchain = binaryResolver.resolveToolchain(settings: settings)
        guard let ytDlp = toolchain.ytDlp else {
            throw YouTubeSearchError.downloaderMissing
        }

        let args = YtDlpCommandBuilder.buildYouTubeSearchArguments(
            query: sanitized,
            limit: limit,
            toolchain: toolchain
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
            throw YouTubeSearchError.failed(code: "launch_failed", message: error.localizedDescription)
        }

        if result.wasCancelled {
            throw YouTubeSearchError.cancelled
        }
        if result.didTimeOut {
            throw YouTubeSearchError.failed(code: "timeout", message: "YouTube search timed out.")
        }
        guard result.exitCode == 0 else {
            let diag = YtDlpDiagnosticClassifier.classifyFailure(
                stderr: result.stderr,
                stdout: result.stdout,
                exitCode: result.exitCode
            )
            throw YouTubeSearchError.failed(code: diag.errorCode, message: diag.message)
        }

        return try YouTubeSearchParser.decodeResults(from: result.stdout, query: sanitized)
    }
}
