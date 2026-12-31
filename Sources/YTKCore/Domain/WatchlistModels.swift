// Path: Sources/YTKCore/Domain/WatchlistModels.swift
// Brief: Define Watchlist domain models, channel/playlist URL normalization, and sync summaries.

import Foundation

public enum WatchlistSourceKind: String, Codable, Sendable, Equatable, CaseIterable {
    case channel
    case playlist
}

public enum WatchlistSyncAction: String, Codable, Sendable, Equatable {
    case checked
    case markedBaseline = "marked_baseline"
}

public struct WatchlistSyncSummary: Codable, Sendable, Equatable {
    public let checkedAt: Date
    public let action: WatchlistSyncAction
    public let newCount: Int
    public let skippedCount: Int
    public let cappedRemainingCount: Int
    public let errorCode: String?
    public let errorMessage: String?

    public init(
        checkedAt: Date = Date(),
        action: WatchlistSyncAction,
        newCount: Int = 0,
        skippedCount: Int = 0,
        cappedRemainingCount: Int = 0,
        errorCode: String? = nil,
        errorMessage: String? = nil
    ) {
        self.checkedAt = checkedAt
        self.action = action
        self.newCount = newCount
        self.skippedCount = skippedCount
        self.cappedRemainingCount = cappedRemainingCount
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }

    public var isError: Bool {
        errorCode != nil || (errorMessage != nil && !(errorMessage?.isEmpty ?? true))
    }
}

public struct WatchlistEntry: Codable, Sendable, Equatable, Identifiable {
    public static let defaultLatestLimit = 5
    public static let minLatestLimit = 1
    public static let maxLatestLimit = 50
    public static let maxKnownVideoIDs = 2000

    public let id: UUID
    public let url: String
    public var title: String
    public var channel: String?
    public var sourceKind: WatchlistSourceKind
    public var selection: VariantSelection
    public var latestLimit: Int
    public var knownVideoIDs: [String]
    public let addedAt: Date
    public var lastCheckedAt: Date?
    public var lastSyncSummary: WatchlistSyncSummary?

    public init(
        id: UUID = UUID(),
        url: String,
        title: String? = nil,
        channel: String? = nil,
        sourceKind: WatchlistSourceKind = .channel,
        selection: VariantSelection = VariantSelection(),
        latestLimit: Int = WatchlistEntry.defaultLatestLimit,
        knownVideoIDs: [String] = [],
        addedAt: Date = Date(),
        lastCheckedAt: Date? = nil,
        lastSyncSummary: WatchlistSyncSummary? = nil
    ) {
        self.id = id
        self.url = url
        let resolvedTitle = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = (resolvedTitle?.isEmpty == false) ? resolvedTitle! : url
        self.channel = channel
        self.sourceKind = sourceKind
        self.selection = selection
        self.latestLimit = Self.clampLatestLimit(latestLimit)
        self.knownVideoIDs = Self.dedupeAndCapKnownIDs(knownVideoIDs)
        self.addedAt = addedAt
        self.lastCheckedAt = lastCheckedAt
        self.lastSyncSummary = lastSyncSummary
    }

    public var clampedLatestLimit: Int {
        Self.clampLatestLimit(latestLimit)
    }

    public var displayTitle: String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? url : trimmed
    }

    public static func clampLatestLimit(_ value: Int) -> Int {
        min(max(value, minLatestLimit), maxLatestLimit)
    }

    public mutating func recordKnownVideoIDs(_ identities: [String]) {
        // Prepend newest identities so capping keeps the most recently observed items.
        knownVideoIDs = Self.dedupeAndCapKnownIDs(identities + knownVideoIDs)
    }

    public static func dedupeAndCapKnownIDs(_ rawIDs: [String]) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        result.reserveCapacity(min(rawIDs.count, maxKnownVideoIDs))
        for raw in rawIDs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed).inserted {
                result.append(trimmed)
                if result.count >= maxKnownVideoIDs {
                    break
                }
            }
        }
        return result
    }
}

public struct WatchlistSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let entries: [WatchlistEntry]

    public init(schemaVersion: Int = WatchlistSnapshot.currentSchemaVersion, entries: [WatchlistEntry]) {
        self.schemaVersion = schemaVersion
        self.entries = entries
    }
}

public struct WatchlistDiscoveredVideo: Sendable, Equatable {
    public let id: String
    public let url: String
    public let canonicalIdentity: String
    public let title: String
    public let channel: String
    public let durationSeconds: Double?
    public let thumbnailURL: String?

    public init(
        id: String,
        url: String,
        canonicalIdentity: String? = nil,
        title: String,
        channel: String,
        durationSeconds: Double? = nil,
        thumbnailURL: String? = nil
    ) {
        self.id = id
        self.url = url
        self.canonicalIdentity = canonicalIdentity ?? URLParser.canonicalIdentity(for: url)
        self.title = title
        self.channel = channel
        self.durationSeconds = durationSeconds
        self.thumbnailURL = thumbnailURL
    }
}

public struct WatchlistFeed: Sendable, Equatable {
    public let title: String
    public let channel: String?
    public let sourceKind: WatchlistSourceKind
    public let videos: [WatchlistDiscoveredVideo]

    public init(
        title: String,
        channel: String? = nil,
        sourceKind: WatchlistSourceKind,
        videos: [WatchlistDiscoveredVideo]
    ) {
        self.title = title
        self.channel = channel
        self.sourceKind = sourceKind
        self.videos = videos
    }
}

public struct NormalizedWatchlistTarget: Sendable, Equatable {
    public let url: String
    public let canonicalIdentity: String
    public let sourceKind: WatchlistSourceKind

    public init(url: String, canonicalIdentity: String, sourceKind: WatchlistSourceKind) {
        self.url = url
        self.canonicalIdentity = canonicalIdentity
        self.sourceKind = sourceKind
    }
}

public enum WatchlistURLNormalizationError: Error, Sendable, Equatable {
    case invalidURL
    case singleVideoNotSupported
}

public enum WatchlistURLNormalizer {
    private static let youtubeHosts: Set<String> = [
        "youtube.com",
        "www.youtube.com",
        "m.youtube.com",
        "music.youtube.com",
    ]

    private static let channelTabs: Set<String> = [
        "videos",
        "shorts",
        "streams",
        "playlists",
        "releases",
        "podcasts",
    ]

    /// Normalize a user-supplied channel or playlist URL into a stable Watchlist target.
    public static func normalize(_ rawURL: String) -> Result<NormalizedWatchlistTarget, WatchlistURLNormalizationError> {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URLParser.isValidHTTPURL(trimmed),
              var components = URLComponents(string: trimmed),
              let rawHost = components.host
        else {
            return .failure(.invalidURL)
        }

        let host = rawHost.lowercased()
        components.scheme = components.scheme?.lowercased()
        components.fragment = nil

        if host == "youtu.be" || host == "www.youtu.be" {
            if let listID = components.queryItems?.first(where: { $0.name == "list" && !($0.value?.isEmpty ?? true) })?.value,
               let url = buildYouTubePlaylistURL(listID: listID)
            {
                return .success(NormalizedWatchlistTarget(url: url, canonicalIdentity: url, sourceKind: .playlist))
            }
            return .failure(.singleVideoNotSupported)
        }

        if youtubeHosts.contains(host) {
            let segments = components.path.split(separator: "/").map(String.init)
            let listID = components.queryItems?.first(where: { $0.name == "list" && !($0.value?.isEmpty ?? true) })?.value

            // Playlist URL or watch URL carrying a list= parameter.
            if let first = segments.first?.lowercased(), first == "playlist" {
                guard let listID, let url = buildYouTubePlaylistURL(listID: listID) else {
                    return .failure(.invalidURL)
                }
                return .success(NormalizedWatchlistTarget(url: url, canonicalIdentity: url, sourceKind: .playlist))
            }

            if let first = segments.first?.lowercased(), first == "watch" {
                if let listID, let url = buildYouTubePlaylistURL(listID: listID) {
                    return .success(NormalizedWatchlistTarget(url: url, canonicalIdentity: url, sourceKind: .playlist))
                }
                return .failure(.singleVideoNotSupported)
            }

            if let first = segments.first?.lowercased(), first == "shorts", segments.count >= 2 {
                return .failure(.singleVideoNotSupported)
            }

            // Channel handle: /@handle or /@handle/<tab>
            if let first = segments.first, first.hasPrefix("@"), first.count > 1 {
                let tab = (segments.count >= 2 && channelTabs.contains(segments[1].lowercased()))
                    ? segments[1].lowercased()
                    : "videos"
                guard let url = buildYouTubePathURL(segments: [first, tab]),
                      let identity = buildYouTubePathURL(segments: [first.lowercased(), tab])
                else {
                    return .failure(.invalidURL)
                }
                return .success(NormalizedWatchlistTarget(url: url, canonicalIdentity: identity, sourceKind: .channel))
            }

            // Legacy/canonical channel paths: /channel/UC..., /c/name, /user/name
            if segments.count >= 2 {
                let prefix = segments[0].lowercased()
                if prefix == "channel" || prefix == "c" || prefix == "user" {
                    let channelID = segments[1]
                    let tab = (segments.count >= 3 && channelTabs.contains(segments[2].lowercased()))
                        ? segments[2].lowercased()
                        : "videos"
                    guard let url = buildYouTubePathURL(segments: [prefix, channelID, tab]) else {
                        return .failure(.invalidURL)
                    }
                    let identity: String
                    if prefix == "channel" {
                        identity = url
                    } else if let lower = buildYouTubePathURL(segments: [prefix, channelID.lowercased(), tab]) {
                        identity = lower
                    } else {
                        return .failure(.invalidURL)
                    }
                    return .success(NormalizedWatchlistTarget(url: url, canonicalIdentity: identity, sourceKind: .channel))
                }
            }

            return .failure(.invalidURL)
        }

        // Allow other valid HTTP(S) feed/playlist URLs supported by yt-dlp.
        components.host = host
        let cleaned = components.string ?? trimmed
        let identity = URLParser.canonicalIdentity(for: cleaned)
        return .success(NormalizedWatchlistTarget(url: cleaned, canonicalIdentity: identity, sourceKind: .playlist))
    }

    /// Reconstruct playlist URLs via URLComponents so percent-encoded query values remain valid.
    private static func buildYouTubePlaylistURL(listID: String) -> String? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = "/playlist"
        components.queryItems = [URLQueryItem(name: "list", value: listID)]
        guard let url = components.string, URLParser.isValidHTTPURL(url) else { return nil }
        return url
    }

    /// Reconstruct channel paths via URLComponents so spaces, non-ASCII handles, and special chars stay percent-encoded.
    private static func buildYouTubePathURL(segments: [String]) -> String? {
        var components = URLComponents()
        components.scheme = "https"
        components.host = "www.youtube.com"
        components.path = "/" + segments.joined(separator: "/")
        guard let url = components.string, URLParser.isValidHTTPURL(url) else { return nil }
        return url
    }

    public static func canonicalIdentity(for rawURL: String) -> String {
        switch normalize(rawURL) {
        case .success(let target):
            return target.canonicalIdentity
        case .failure:
            return URLParser.canonicalIdentity(for: rawURL)
        }
    }
}
