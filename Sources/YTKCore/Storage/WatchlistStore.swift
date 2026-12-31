// Path: Sources/YTKCore/Storage/WatchlistStore.swift
// Brief: Crash-safe JSON persistence for Watchlist entries in ~/Library/Application Support/YTK/watchlist.json.

import Foundation

public final class WatchlistStore: Sendable {
    public let fileURL: URL

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() -> [WatchlistEntry] {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: fileURL),
              let snapshot = try? decoder.decode(WatchlistSnapshot.self, from: data)
        else {
            preserveCorruptWatchlistFileIfNeeded(at: fileURL)
            return []
        }

        var seenIdentities: Set<String> = []
        return snapshot.entries.compactMap { entry in
            guard URLParser.isValidHTTPURL(entry.url) else { return nil }
            let identity = WatchlistURLNormalizer.canonicalIdentity(for: entry.url)
            guard seenIdentities.insert(identity).inserted else { return nil }
            var sanitized = entry
            sanitized.latestLimit = WatchlistEntry.clampLatestLimit(entry.latestLimit)
            sanitized.knownVideoIDs = WatchlistEntry.dedupeAndCapKnownIDs(entry.knownVideoIDs)
            return sanitized
        }
    }

    public func save(_ entries: [WatchlistEntry]) throws {
        try FileManager.default.createDirectory(
            at: fileURL.deletingLastPathComponent(),
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        let data = try encoder.encode(WatchlistSnapshot(entries: entries))
        try data.write(to: fileURL, options: .atomic)
    }

    private func preserveCorruptWatchlistFileIfNeeded(at fileURL: URL) {
        let fm = FileManager.default
        guard fm.fileExists(atPath: fileURL.path) else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let backupURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(fileURL.lastPathComponent).corrupt-\(stamp)")
        try? fm.copyItem(at: fileURL, to: backupURL)
    }
}
