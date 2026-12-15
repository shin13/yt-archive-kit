// Path: Sources/YTKCore/Domain/ArchiveModels.swift
// Brief: Define core archive domain models, invariants, URL parsing, and parent status aggregation.

import Foundation

public enum ArchiveMode: String, Codable, Sendable, CaseIterable {
    case video
    case audio
}

public enum VideoQuality: String, Codable, Sendable, CaseIterable, Identifiable {
    case p720 = "720p"
    case p1080 = "1080p"

    public var id: String { rawValue }

    public var maxHeight: Int {
        switch self {
        case .p720: return 720
        case .p1080: return 1080
        }
    }

    public var preset: ArchivePreset {
        switch self {
        case .p720: return .video720p
        case .p1080: return .video1080p
        }
    }
}

public enum ArchivePreset: String, Codable, Sendable, CaseIterable, Identifiable {
    case audioMP3 = "audio_mp3"
    case video720p = "video_720p"
    case video1080p = "video_1080p"

    public var id: String { rawValue }

    public var mode: ArchiveMode {
        switch self {
        case .audioMP3: return .audio
        case .video720p, .video1080p: return .video
        }
    }

    public var displayName: String {
        switch self {
        case .audioMP3: return "Audio MP3"
        case .video720p: return "Video 720p"
        case .video1080p: return "Video 1080p"
        }
    }

    public var shortLabel: String {
        switch self {
        case .audioMP3: return "MP3"
        case .video720p: return "720p"
        case .video1080p: return "1080p"
        }
    }
}

public enum ArchiveStatus: String, Codable, Sendable, CaseIterable {
    case queued
    case inspecting
    case downloading
    case succeeded
    case skipped
    case partial
    case failed
    case cancelled
    case timedOut = "timed_out"
    case inspectionFailed = "inspection_failed"

    public var isTerminal: Bool {
        switch self {
        case .succeeded, .skipped, .partial, .failed, .cancelled, .timedOut, .inspectionFailed:
            return true
        case .queued, .inspecting, .downloading:
            return false
        }
    }

    public var isActive: Bool {
        switch self {
        case .inspecting, .downloading:
            return true
        default:
            return false
        }
    }

    public var canRetry: Bool {
        switch self {
        case .failed, .partial, .cancelled, .timedOut, .inspectionFailed, .skipped:
            return true
        default:
            return false
        }
    }

    public var displayLabel: String {
        switch self {
        case .queued: return "Ready"
        case .inspecting: return "Fetching Info…"
        case .downloading: return "Downloading…"
        case .succeeded: return "Completed"
        case .skipped: return "Skipped"
        case .partial: return "Partial"
        case .failed: return "Failed"
        case .cancelled: return "Cancelled"
        case .timedOut: return "Timed Out"
        case .inspectionFailed: return "Inspect Failed"
        }
    }
}

/// Per-item format selection enforcing at least one selected output (Audio MP3 and/or one or more Video qualities).
public struct VariantSelection: Codable, Sendable, Equatable, Hashable {
    public var includeAudio: Bool
    public var videoQualities: Set<VideoQuality>

    private enum CodingKeys: String, CodingKey {
        case includeAudio
        case videoQualities
        // Legacy single-quality key preserved for decoding persisted v1.0.0 settings/queue files.
        case videoQuality
    }

    public init(includeAudio: Bool = false, videoQualities: Set<VideoQuality> = [.p1080]) {
        if !includeAudio && videoQualities.isEmpty {
            self.includeAudio = false
            self.videoQualities = [.p1080]
        } else {
            self.includeAudio = includeAudio
            self.videoQualities = videoQualities
        }
    }

    public init(includeAudio: Bool = false, videoQuality: VideoQuality?) {
        self.init(includeAudio: includeAudio, videoQualities: videoQuality.map { [$0] } ?? [])
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedAudio = try container.decodeIfPresent(Bool.self, forKey: .includeAudio) ?? false
        if let decodedVideos = try container.decodeIfPresent([VideoQuality].self, forKey: .videoQualities) {
            self.init(includeAudio: decodedAudio, videoQualities: Set(decodedVideos))
        } else {
            let legacyVideo = try container.decodeIfPresent(VideoQuality.self, forKey: .videoQuality)
            self.init(includeAudio: decodedAudio, videoQualities: legacyVideo.map { [$0] } ?? [])
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(includeAudio, forKey: .includeAudio)
        let orderedVideos = VideoQuality.allCases.filter { videoQualities.contains($0) }
        try container.encode(orderedVideos, forKey: .videoQualities)
    }

    public var selectedPresets: [ArchivePreset] {
        var presets = VideoQuality.allCases
            .filter { videoQualities.contains($0) }
            .map(\.preset)
        if includeAudio {
            presets.append(.audioMP3)
        }
        return presets
    }

    public func contains(_ quality: VideoQuality) -> Bool {
        videoQualities.contains(quality)
    }

    public mutating func toggleAudio() {
        if includeAudio && videoQualities.isEmpty {
            return
        }
        includeAudio.toggle()
    }

    public mutating func setVideoQualities(_ qualities: Set<VideoQuality>) {
        if qualities.isEmpty && !includeAudio {
            return
        }
        videoQualities = qualities
    }

    public mutating func toggleVideoQuality(_ quality: VideoQuality) {
        if videoQualities.contains(quality) {
            if videoQualities.count > 1 || includeAudio {
                videoQualities.remove(quality)
            }
        } else {
            videoQualities.insert(quality)
        }
    }
}

public struct MediaMetadata: Codable, Sendable, Equatable, Hashable {
    public let title: String
    public let channel: String
    public let author: String?
    public let playlistTitle: String?
    public let playlistItemCount: Int?
    public let durationSeconds: Double?
    public let webpageURL: String
    public let thumbnailURL: String?

    public var isPlaylist: Bool {
        if let playlistTitle, !playlistTitle.isEmpty {
            return true
        }
        if let playlistItemCount, playlistItemCount > 1 {
            return true
        }
        return false
    }

    public var displayAuthor: String {
        if let author, !author.isEmpty {
            return author
        }
        return channel
    }

    public init(
        title: String,
        channel: String,
        author: String? = nil,
        playlistTitle: String? = nil,
        playlistItemCount: Int? = nil,
        durationSeconds: Double? = nil,
        webpageURL: String,
        thumbnailURL: String? = nil
    ) {
        self.title = title
        self.channel = channel
        self.author = author
        self.playlistTitle = playlistTitle
        self.playlistItemCount = playlistItemCount
        self.durationSeconds = durationSeconds
        self.webpageURL = webpageURL
        self.thumbnailURL = thumbnailURL
    }
}

public struct DownloadProgress: Codable, Sendable, Equatable, Hashable {
    public var fractionCompleted: Double?
    public var percentText: String?
    public var speedText: String?
    public var etaText: String?
    public var playlistIndex: Int?
    public var playlistCount: Int?
    public var currentChannel: String?
    public var currentAuthor: String?
    public var currentItemTitle: String?
    public var activePreset: ArchivePreset?

    public init(
        fractionCompleted: Double? = nil,
        percentText: String? = nil,
        speedText: String? = nil,
        etaText: String? = nil,
        playlistIndex: Int? = nil,
        playlistCount: Int? = nil,
        currentChannel: String? = nil,
        currentAuthor: String? = nil,
        currentItemTitle: String? = nil,
        activePreset: ArchivePreset? = nil
    ) {
        self.fractionCompleted = fractionCompleted
        self.percentText = percentText
        self.speedText = speedText
        self.etaText = etaText
        self.playlistIndex = playlistIndex
        self.playlistCount = playlistCount
        self.currentChannel = currentChannel
        self.currentAuthor = currentAuthor
        self.currentItemTitle = currentItemTitle
        self.activePreset = activePreset
    }

    public var summaryText: String {
        var parts: [String] = []
        if let activePreset {
            parts.append(activePreset.shortLabel)
        }
        if let index = playlistIndex, let count = playlistCount, count > 1 {
            parts.append("\(index)/\(count)")
        }
        if let percentText, !percentText.isEmpty {
            parts.append(percentText)
        }
        if let speedText, !speedText.isEmpty, speedText != "Unknown B/s", speedText != "N/A" {
            parts.append(speedText)
        }
        if let etaText, !etaText.isEmpty, etaText != "Unknown", etaText != "N/A" {
            parts.append("ETA \(etaText)")
        }
        return parts.joined(separator: " • ")
    }
}

public struct FailedPlaylistItem: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: String { "\(playlistIndex ?? 0)-\(url)" }
    public let url: String
    public let title: String?
    public let playlistIndex: Int?
    public let reason: String

    public init(url: String, title: String? = nil, playlistIndex: Int? = nil, reason: String) {
        self.url = url
        self.title = title
        self.playlistIndex = playlistIndex
        self.reason = reason
    }
}

public struct ArchiveVariantResult: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var id: UUID { variantID }
    public let variantID: UUID
    public let preset: ArchivePreset
    public let mode: ArchiveMode
    public let status: ArchiveStatus
    public let outputPaths: [String]
    public let errorCode: String?
    public let message: String?
    public let failedItems: [FailedPlaylistItem]
    public let startedAt: Date
    public let finishedAt: Date

    public init(
        variantID: UUID = UUID(),
        preset: ArchivePreset,
        mode: ArchiveMode? = nil,
        status: ArchiveStatus,
        outputPaths: [String] = [],
        errorCode: String? = nil,
        message: String? = nil,
        failedItems: [FailedPlaylistItem] = [],
        startedAt: Date = Date(),
        finishedAt: Date = Date()
    ) {
        self.variantID = variantID
        self.preset = preset
        self.mode = mode ?? preset.mode
        self.status = status
        self.outputPaths = outputPaths
        self.errorCode = errorCode
        self.message = message
        self.failedItems = failedItems
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

public struct QueueItem: Codable, Sendable, Equatable, Identifiable {
    public let id: UUID
    public let url: String
    public let addedAt: Date
    public var metadata: MediaMetadata?
    public var selection: VariantSelection
    public var status: ArchiveStatus
    public var progress: DownloadProgress?
    public var variantResults: [ArchiveVariantResult]
    public var errorCode: String?
    public var errorMessage: String?

    public init(
        id: UUID = UUID(),
        url: String,
        addedAt: Date = Date(),
        metadata: MediaMetadata? = nil,
        selection: VariantSelection = VariantSelection(),
        status: ArchiveStatus = .queued,
        progress: DownloadProgress? = nil,
        variantResults: [ArchiveVariantResult] = [],
        errorCode: String? = nil,
        errorMessage: String? = nil
    ) {
        self.id = id
        self.url = url
        self.addedAt = addedAt
        self.metadata = metadata
        self.selection = selection
        self.status = status
        self.progress = progress
        self.variantResults = variantResults
        self.errorCode = errorCode
        self.errorMessage = errorMessage
    }

    public var displayTitle: String {
        if let metadata {
            if let playlist = metadata.playlistTitle, !playlist.isEmpty {
                return playlist
            }
            if !metadata.title.isEmpty {
                return metadata.title
            }
        }
        return url
    }

    public var primaryOutputPath: String? {
        variantResults.flatMap(\.outputPaths).first
    }

    public var allOutputPaths: [String] {
        variantResults.flatMap(\.outputPaths)
    }

    public var allFailedPlaylistItems: [FailedPlaylistItem] {
        variantResults.flatMap(\.failedItems)
    }
}

public enum URLParser {
    private static let volatileYouTubeQueryParams: Set<String> = [
        "si", "t", "feature", "pp", "ab_channel", "utm_source", "utm_medium", "utm_campaign",
    ]

    /// Extract validated HTTP(S) URLs from single-line or multi-line input while preserving order and deduplicating canonically.
    public static func extractURLs(from rawText: String) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        let lines = rawText.components(separatedBy: .newlines)
        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, isValidHTTPURL(trimmed) else { continue }
            let identity = canonicalIdentity(for: trimmed)
            if seen.insert(identity).inserted {
                result.append(trimmed)
            }
        }
        return result
    }

    public static func isValidHTTPURL(_ candidate: String) -> Bool {
        let trimmed = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              !trimmed.hasPrefix("-"),
              let components = URLComponents(string: trimmed),
              let scheme = components.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil
        else {
            return false
        }
        return true
    }

    /// Normalize equivalent YouTube links (youtu.be, m.youtube.com, ?si=, &t=) to a stable identity for dedupe & preflight.
    public static func canonicalIdentity(for rawURL: String) -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var components = URLComponents(string: trimmed),
              let host = components.host?.lowercased()
        else {
            return trimmed
        }

        components.scheme = components.scheme?.lowercased()
        components.fragment = nil

        if host == "youtu.be" || host == "www.youtu.be" {
            let videoID = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            if !videoID.isEmpty {
                let listParam = components.queryItems?.first(where: { $0.name == "list" })?.value
                if let listParam, !listParam.isEmpty {
                    return "https://www.youtube.com/watch?list=\(listParam)&v=\(videoID)"
                }
                return "https://www.youtube.com/watch?v=\(videoID)"
            }
        }

        if host == "youtube.com" || host == "www.youtube.com" || host == "m.youtube.com" || host == "music.youtube.com" {
            let pathSegments = components.path.split(separator: "/").map(String.init)
            if pathSegments.count >= 2 && pathSegments[0].lowercased() == "shorts" && !pathSegments[1].isEmpty {
                return "https://www.youtube.com/watch?v=\(pathSegments[1])"
            }

            components.host = "www.youtube.com"
            components.scheme = "https"
            if let items = components.queryItems {
                let filtered = items
                    .filter { !volatileYouTubeQueryParams.contains($0.name.lowercased()) }
                    .sorted { $0.name < $1.name }
                components.queryItems = filtered.isEmpty ? nil : filtered
            }
            return components.string ?? trimmed
        }

        components.host = host
        return components.string ?? trimmed
    }
}

public enum ParentStatusAggregator {
    public static func aggregate(_ results: [ArchiveVariantResult]) -> ArchiveStatus {
        guard !results.isEmpty else { return .failed }
        let statuses = results.map(\.status)

        if statuses.allSatisfy({ $0 == .succeeded }) {
            return .succeeded
        }
        if statuses.allSatisfy({ $0 == .skipped }) {
            return .skipped
        }
        if statuses.allSatisfy({ $0 == .succeeded || $0 == .skipped }) {
            return .succeeded
        }
        if statuses.allSatisfy({ $0 == .cancelled }) {
            return .cancelled
        }
        if statuses.allSatisfy({ $0 == .timedOut }) {
            return .timedOut
        }
        if statuses.allSatisfy({ $0 == .failed }) {
            return .failed
        }
        // Only classify as partial when at least one variant actually succeeded, partially succeeded, or skipped.
        if statuses.contains(where: { $0 == .succeeded || $0 == .partial || $0 == .skipped }) {
            return .partial
        }
        if statuses.contains(.failed) {
            return .failed
        }
        if statuses.contains(.timedOut) {
            return .timedOut
        }
        return .cancelled
    }
}

/// UX-prioritized queue grouping: Downloading → Fetching Info → Needs Attention → Ready → Completed.
public enum QueueGroupKind: Int, CaseIterable, Identifiable, Sendable, Comparable {
    case active = 0
    case inspecting = 1
    case attention = 2
    case queued = 3
    case completed = 4

    public var id: Int { rawValue }

    public static func < (lhs: QueueGroupKind, rhs: QueueGroupKind) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    public static func kind(for status: ArchiveStatus) -> QueueGroupKind {
        switch status {
        case .downloading:
            return .active
        case .inspecting:
            return .inspecting
        case .failed, .inspectionFailed, .partial, .timedOut, .cancelled:
            return .attention
        case .queued:
            return .queued
        case .succeeded, .skipped:
            return .completed
        }
    }
}

public struct QueueGroup: Identifiable, Sendable, Equatable {
    public var id: QueueGroupKind { kind }
    public let kind: QueueGroupKind
    public let items: [QueueItem]

    public init(kind: QueueGroupKind, items: [QueueItem]) {
        self.kind = kind
        self.items = items
    }
}

public enum QueueGrouper {
    public static func group(_ items: [QueueItem]) -> [QueueGroup] {
        var buckets: [QueueGroupKind: [QueueItem]] = [:]
        for item in items {
            let kind = QueueGroupKind.kind(for: item.status)
            buckets[kind, default: []].append(item)
        }
        return QueueGroupKind.allCases.compactMap { kind in
            guard let groupItems = buckets[kind], !groupItems.isEmpty else { return nil }
            return QueueGroup(kind: kind, items: groupItems)
        }
    }
}
