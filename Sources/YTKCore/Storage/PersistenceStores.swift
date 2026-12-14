// Path: Sources/YTKCore/Storage/PersistenceStores.swift
// Brief: Thread-safe JSONL history store, symlink-safe output validation, preset-scoped presence checking, and crash-safe persistence.

import Darwin
import Foundation

public struct HistoryRecord: Codable, Sendable, Equatable, Identifiable {
    public static let currentSchemaVersion = 1

    public var id: UUID { variantID }
    public let schemaVersion: Int
    public let jobID: UUID
    public let itemID: UUID
    public let variantID: UUID
    public let recordedAt: Date
    public let url: String
    public let title: String
    public let channel: String
    public let playlistTitle: String?
    public let mode: ArchiveMode
    public let preset: ArchivePreset
    public let status: ArchiveStatus
    public let errorCode: String?
    public let message: String?
    public let outputPaths: [String]
    public let startedAt: Date
    public let finishedAt: Date

    public init(
        schemaVersion: Int = HistoryRecord.currentSchemaVersion,
        jobID: UUID = UUID(),
        itemID: UUID,
        variantID: UUID = UUID(),
        recordedAt: Date = Date(),
        url: String,
        title: String,
        channel: String,
        playlistTitle: String? = nil,
        mode: ArchiveMode,
        preset: ArchivePreset,
        status: ArchiveStatus,
        errorCode: String? = nil,
        message: String? = nil,
        outputPaths: [String] = [],
        startedAt: Date = Date(),
        finishedAt: Date = Date()
    ) {
        self.schemaVersion = schemaVersion
        self.jobID = jobID
        self.itemID = itemID
        self.variantID = variantID
        self.recordedAt = recordedAt
        self.url = url
        self.title = title
        self.channel = channel
        self.playlistTitle = playlistTitle
        self.mode = mode
        self.preset = preset
        self.status = status
        self.errorCode = errorCode
        self.message = message
        self.outputPaths = outputPaths
        self.startedAt = startedAt
        self.finishedAt = finishedAt
    }
}

public final class HistoryStore: @unchecked Sendable {
    public let fileURL: URL
    private let lock = NSLock()

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func append(_ records: [HistoryRecord]) throws {
        guard !records.isEmpty else { return }

        let encoder = Self.makeEncoder()
        var chunk = Data()
        for record in records {
            precondition(record.status.isTerminal, "Only terminal archive results may be written to history")
            let line = try encoder.encode(record)
            chunk.append(line)
            chunk.append(0x0A)
        }

        try lock.withLock {
            let fm = FileManager.default
            try fm.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700]
            )

            // Use O_APPEND | O_EXLOCK so concurrent threads or processes never interleave lines.
            let fd = fileURL.path.withCString { cPath in
                Darwin.open(cPath, O_WRONLY | O_CREAT | O_APPEND | O_EXLOCK, mode_t(0o600))
            }
            guard fd >= 0 else {
                throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
            }
            defer {
                Darwin.close(fd)
            }

            let bytes = Array(chunk)
            var written = 0
            bytes.withUnsafeBytes { rawBuffer in
                guard let base = rawBuffer.baseAddress else { return }
                while written < bytes.count {
                    let n = Darwin.write(fd, base.advanced(by: written), bytes.count - written)
                    if n > 0 {
                        written += n
                    } else if n == -1 && errno == EINTR {
                        continue
                    } else {
                        break
                    }
                }
            }
        }
    }

    public func readAll() throws -> [HistoryRecord] {
        try lock.withLock {
            guard FileManager.default.fileExists(atPath: fileURL.path) else {
                return []
            }
            let rawData = try Data(contentsOf: fileURL)
            let decoder = Self.makeDecoder()
            var records: [HistoryRecord] = []

            // Split raw bytes by newline so one invalid UTF-8 byte never discards the entire history file.
            for lineSlice in rawData.split(separator: 0x0A, omittingEmptySubsequences: true) {
                let lineData = Data(lineSlice)
                if let decoded = try? decoder.decode(HistoryRecord.self, from: lineData) {
                    records.append(decoded)
                }
            }
            return records.sorted { $0.recordedAt > $1.recordedAt }
        }
    }

    public func clear() throws {
        try lock.withLock {
            let fm = FileManager.default
            if fm.fileExists(atPath: fileURL.path) {
                try fm.removeItem(at: fileURL)
            }
        }
    }

    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

public enum OutputFileValidator {
    /// A successful archive requires at least one existing non-empty regular file (resolving symlinks safely).
    public static func existingNonEmptyFiles(from paths: [String]) -> [String] {
        paths.filter { path in
            let resolvedURL = URL(fileURLWithPath: path).resolvingSymlinksInPath()
            guard let values = try? resolvedURL.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
                  values.isRegularFile == true,
                  let size = values.fileSize,
                  size > 0
            else {
                return false
            }
            return true
        }
    }
}

public struct PresenceCheckResult: Sendable, Equatable {
    public let url: String
    public let preset: ArchivePreset
    public let existingPaths: [String]

    public var isArchivedOnDisk: Bool {
        !existingPaths.isEmpty
    }
}

public struct PresenceChecker: Sendable {
    private let historyStore: HistoryStore

    public init(historyStore: HistoryStore) {
        self.historyStore = historyStore
    }

    public func check(
        url: String,
        preset: ArchivePreset,
        preloadedRecords: [HistoryRecord]? = nil
    ) -> PresenceCheckResult {
        let records = preloadedRecords ?? ((try? historyStore.readAll()) ?? [])
        let targetIdentity = URLParser.canonicalIdentity(for: url)

        for record in records where record.preset == preset && record.status == .succeeded {
            guard URLParser.canonicalIdentity(for: record.url) == targetIdentity else { continue }
            let existing = OutputFileValidator.existingNonEmptyFiles(from: record.outputPaths)
            if !existing.isEmpty {
                return PresenceCheckResult(url: url, preset: preset, existingPaths: existing)
            }
        }
        return PresenceCheckResult(url: url, preset: preset, existingPaths: [])
    }

    public func check(url: String, mode: ArchiveMode, preloadedRecords: [HistoryRecord]? = nil) -> PresenceCheckResult {
        let fallbackPreset: ArchivePreset = (mode == .audio) ? .audioMP3 : .video1080p
        let records = preloadedRecords ?? ((try? historyStore.readAll()) ?? [])
        let targetIdentity = URLParser.canonicalIdentity(for: url)

        for record in records where record.mode == mode && record.status == .succeeded {
            guard URLParser.canonicalIdentity(for: record.url) == targetIdentity else { continue }
            let existing = OutputFileValidator.existingNonEmptyFiles(from: record.outputPaths)
            if !existing.isEmpty {
                return PresenceCheckResult(url: url, preset: record.preset, existingPaths: existing)
            }
        }
        return PresenceCheckResult(url: url, preset: fallbackPreset, existingPaths: [])
    }
}

private func preserveCorruptFileIfNeeded(at fileURL: URL) {
    let fm = FileManager.default
    guard fm.fileExists(atPath: fileURL.path) else { return }
    let stamp = Int(Date().timeIntervalSince1970)
    let backupURL = fileURL.deletingLastPathComponent()
        .appendingPathComponent("\(fileURL.lastPathComponent).corrupt-\(stamp)")
    try? fm.copyItem(at: fileURL, to: backupURL)
}

public final class SettingsStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() -> AppSettings {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return AppSettings()
        }
        guard let data = try? Data(contentsOf: fileURL),
              let settings = try? JSONDecoder().decode(AppSettings.self, from: data)
        else {
            preserveCorruptFileIfNeeded(at: fileURL)
            return AppSettings()
        }
        return settings
    }

    public func save(_ settings: AppSettings) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(settings)
        try data.write(to: fileURL, options: .atomic)
    }
}

public struct QueueSnapshot: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1
    public let schemaVersion: Int
    public let items: [QueueItem]

    public init(schemaVersion: Int = QueueSnapshot.currentSchemaVersion, items: [QueueItem]) {
        self.schemaVersion = schemaVersion
        self.items = items
    }
}

public final class QueueStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() -> [QueueItem] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? decoder.decode(QueueSnapshot.self, from: data)
        else {
            preserveCorruptFileIfNeeded(at: fileURL)
            return []
        }

        return snapshot.items.compactMap { item in
            guard URLParser.isValidHTTPURL(item.url) else { return nil }
            var copy = item
            if copy.status == .downloading {
                copy.status = .cancelled
                copy.progress = nil
                copy.errorCode = "interrupted"
                copy.errorMessage = "Interrupted when app closed. Retry to resume."
            } else if copy.status == .inspecting {
                copy.status = .queued
                copy.progress = nil
            }
            return copy
        }
    }

    public func save(_ items: [QueueItem]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        let data = try encoder.encode(QueueSnapshot(items: items))
        try data.write(to: fileURL, options: .atomic)
    }
}
