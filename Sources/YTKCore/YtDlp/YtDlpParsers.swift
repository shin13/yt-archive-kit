// Path: Sources/YTKCore/YtDlp/YtDlpParsers.swift
// Brief: Parse yt-dlp metadata JSON, live progress streams, JSON item lifecycle events, and prioritized failure diagnostics.

import Foundation

public enum YtDlpJSONExtractor {
    /// Extract the top-level JSON dictionary from yt-dlp stdout while tolerating leading warnings or pretty-printed JSON.
    public static func extractTopLevelObject(from stdout: String) -> [String: Any]? {
        let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("{"),
           let data = trimmed.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            return obj
        }

        var fallbackLineObj: [String: Any]?
        for rawLine in stdout.components(separatedBy: .newlines).reversed() {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("{"),
                  let data = line.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            if obj["entries"] != nil || obj["_type"] != nil {
                return obj
            }
            if fallbackLineObj == nil {
                fallbackLineObj = obj
            }
        }
        if let fallbackLineObj {
            return fallbackLineObj
        }

        if let jsonStart = trimmed.firstIndex(of: "{"),
           let data = String(trimmed[jsonStart...]).data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        {
            return obj
        }
        return nil
    }

    public static func isLikelyYouTubeID(_ candidate: String) -> Bool {
        guard candidate.count >= 6, candidate.count <= 36, !candidate.contains("/"), !candidate.contains(" ") else {
            return false
        }
        return candidate.allSatisfy { ch in
            ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-")
        }
    }
}

public struct YtDlpDiagnostic: Sendable, Equatable {
    public let errorCode: String
    public let message: String

    public init(errorCode: String, message: String) {
        self.errorCode = errorCode
        self.message = message
    }
}

public enum YtDlpProgressParser {
    public static func parse(line: String, activePreset: ArchivePreset?) -> DownloadProgress? {
        guard line.hasPrefix(YtDlpCommandBuilder.progressPrefix) else { return nil }
        let payload = String(line.dropFirst(YtDlpCommandBuilder.progressPrefix.count))
        let parts = payload.components(separatedBy: "\t")
        guard parts.count >= 6 else { return nil }

        let rawPercent = parts[0].trimmingCharacters(in: .whitespacesAndNewlines)
        let rawSpeed = parts[1].trimmingCharacters(in: .whitespacesAndNewlines)
        let rawETA = parts[2].trimmingCharacters(in: .whitespacesAndNewlines)
        let rawIndex = parts[3].trimmingCharacters(in: .whitespacesAndNewlines)
        let rawCount = parts[4].trimmingCharacters(in: .whitespacesAndNewlines)

        let channel: String?
        let author: String?
        let title: String?

        if parts.count >= 8 {
            channel = normalizeNA(parts[5])
            author = normalizeNA(parts[6])
            title = normalizeNA(parts[7...].joined(separator: "\t"))
        } else {
            channel = nil
            author = nil
            title = normalizeNA(parts[5...].joined(separator: "\t"))
        }

        let fraction = parseFraction(from: rawPercent)
        let playlistIndex = parseOptionalInt(rawIndex)
        let playlistCount = parseOptionalInt(rawCount)

        return DownloadProgress(
            fractionCompleted: fraction,
            percentText: normalizeNA(rawPercent),
            speedText: normalizeNA(rawSpeed),
            etaText: normalizeNA(rawETA),
            playlistIndex: playlistIndex,
            playlistCount: playlistCount,
            currentChannel: channel,
            currentAuthor: author,
            currentItemTitle: title,
            activePreset: activePreset
        )
    }

    private static func parseFraction(from rawPercent: String) -> Double? {
        let cleaned = rawPercent.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
        guard let numeric = Double(cleaned) else { return nil }
        return min(max(numeric / 100.0, 0.0), 1.0)
    }

    private static func parseOptionalInt(_ raw: String) -> Int? {
        guard let cleaned = normalizeNA(raw) else { return nil }
        return Int(cleaned)
    }

    private static func normalizeNA(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty || trimmed == "NA" || trimmed == "None" {
            return nil
        }
        return trimmed
    }
}

public struct StartedItemEvent: Sendable, Equatable {
    public let url: String
    public let title: String?
    public let playlistIndex: Int?
    public let playlistCount: Int?
}

public struct CompletedItemEvent: Sendable, Equatable {
    public let url: String
    public let filepath: String
    public let title: String?
    public let playlistIndex: Int?
    public let playlistCount: Int?
}

public struct ParsedItemEvents: Sendable, Equatable {
    public let started: [StartedItemEvent]
    public let completed: [CompletedItemEvent]
    public let missingCompletions: [FailedPlaylistItem]
}

private struct RawItemEventPayload: Decodable {
    let webpage_url: String?
    let filepath: String?
    let title: String?
    let playlist_index: Int?
    let n_entries: Int?
}

/// Incremental tracker for yt-dlp item start/done/skip markers so huge playlists never need full stdout retention.
public final class IncrementalItemEventAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var started: [StartedItemEvent] = []
    private var completed: [CompletedItemEvent] = []
    private var sawArchiveSkip: Bool = false

    public init() {}

    public func consume(line: String) {
        let cleaned = line.trimmingCharacters(in: .newlines)
        if cleaned.lowercased().contains("has already been recorded in the archive") {
            lock.lock()
            sawArchiveSkip = true
            lock.unlock()
        }
        if let event = YtDlpItemEventParser.parseStartLine(cleaned) {
            lock.lock()
            started.append(event)
            lock.unlock()
        } else if let event = YtDlpItemEventParser.parseDoneLine(cleaned) {
            lock.lock()
            completed.append(event)
            lock.unlock()
        }
    }

    public func finish() -> (events: ParsedItemEvents, sawArchiveSkip: Bool) {
        lock.lock()
        let s = started
        let c = completed
        let skipped = sawArchiveSkip
        lock.unlock()
        return (YtDlpItemEventParser.buildSummary(started: s, completed: c), skipped)
    }
}

public enum YtDlpItemEventParser {
    public static func parse(stdout: String) -> ParsedItemEvents {
        var started: [StartedItemEvent] = []
        var completed: [CompletedItemEvent] = []

        for rawLine in stdout.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .newlines)
            if let event = parseStartLine(line) {
                started.append(event)
            } else if let event = parseDoneLine(line) {
                completed.append(event)
            }
        }
        return buildSummary(started: started, completed: completed)
    }

    public static func parseStartLine(_ line: String) -> StartedItemEvent? {
        guard line.hasPrefix(YtDlpCommandBuilder.itemStartPrefix) else { return nil }
        let payload = String(line.dropFirst(YtDlpCommandBuilder.itemStartPrefix.count))

        if payload.hasPrefix("{"),
           let data = payload.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(RawItemEventPayload.self, from: data),
           let url = decoded.webpage_url, !url.isEmpty
        {
            return StartedItemEvent(
                url: url,
                title: normalize(decoded.title),
                playlistIndex: decoded.playlist_index,
                playlistCount: decoded.n_entries
            )
        }

        // Legacy TSV fallback for hand-crafted fixtures/tests.
        let parts = payload.components(separatedBy: "\t")
        guard parts.count >= 4 else { return nil }
        return StartedItemEvent(
            url: parts[0],
            title: normalize(parts[1]),
            playlistIndex: Int(parts[2]),
            playlistCount: Int(parts[3])
        )
    }

    public static func parseDoneLine(_ line: String) -> CompletedItemEvent? {
        guard line.hasPrefix(YtDlpCommandBuilder.itemDonePrefix) else { return nil }
        let payload = String(line.dropFirst(YtDlpCommandBuilder.itemDonePrefix.count))

        if payload.hasPrefix("{"),
           let data = payload.data(using: .utf8),
           let decoded = try? JSONDecoder().decode(RawItemEventPayload.self, from: data),
           let url = decoded.webpage_url,
           let filepath = decoded.filepath, !filepath.isEmpty
        {
            return CompletedItemEvent(
                url: url,
                filepath: filepath,
                title: normalize(decoded.title),
                playlistIndex: decoded.playlist_index,
                playlistCount: decoded.n_entries
            )
        }

        let parts = payload.components(separatedBy: "\t")
        guard parts.count >= 5 else { return nil }
        return CompletedItemEvent(
            url: parts[0],
            filepath: parts[1],
            title: normalize(parts[2]),
            playlistIndex: Int(parts[3]),
            playlistCount: Int(parts[4])
        )
    }

    public static func buildSummary(
        started: [StartedItemEvent],
        completed: [CompletedItemEvent]
    ) -> ParsedItemEvents {
        let completedKeys = Set(completed.map { key(url: $0.url, index: $0.playlistIndex) })
        var missing: [FailedPlaylistItem] = []
        for event in started {
            let eventKey = key(url: event.url, index: event.playlistIndex)
            if !completedKeys.contains(eventKey) {
                missing.append(
                    FailedPlaylistItem(
                        url: event.url,
                        title: event.title,
                        playlistIndex: event.playlistIndex,
                        reason: "Did not finish downloading"
                    )
                )
            }
        }
        return ParsedItemEvents(started: started, completed: completed, missingCompletions: missing)
    }

    private static func key(url: String, index: Int?) -> String {
        "\(index ?? 0)|\(URLParser.canonicalIdentity(for: url))"
    }

    private static func normalize(_ value: String?) -> String? {
        guard let value else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmed.isEmpty || trimmed == "NA" || trimmed == "None") ? nil : trimmed
    }
}

public enum AuthFailureGuidanceKind: String, Sendable, Equatable {
    case signInRequired
    case sessionExpired
    case browserCookieAccess
    case privateOrMembersOnly
}

public enum YtDlpDiagnosticClassifier {
    public static func isArchiveSkipped(stdout: String, stderr: String) -> Bool {
        let combined = "\(stdout)\n\(stderr)".lowercased()
        return combined.contains("has already been recorded in the archive")
    }

    /// Distinguish the root cause of an authentication/cookie error so the UI can show actionable recovery steps.
    public static func authGuidanceKind(for message: String) -> AuthFailureGuidanceKind {
        let lower = message.lowercased()
        if lower.contains("cookies database")
            || lower.contains("failed to decrypt")
            || lower.contains("cannot decrypt")
            || lower.contains("database is locked")
            || lower.contains("could not copy")
            || (lower.contains("cookie") && (lower.contains("could not find") || lower.contains("permission denied") || lower.contains("operation not permitted")))
        {
            return .browserCookieAccess
        }
        if lower.contains("cookies are no longer valid")
            || lower.contains("cookies have expired")
            || lower.contains("cookie is invalid")
        {
            return .sessionExpired
        }
        if lower.contains("private video")
            || lower.contains("members-only")
            || lower.contains("members only")
            || lower.contains("join this channel")
            || lower.contains("channel's members")
        {
            return .privateOrMembersOnly
        }
        return .signInRequired
    }

    public static func classifyFailure(stderr: String, stdout: String, exitCode: Int32) -> YtDlpDiagnostic {
        let combined = "\(stderr)\n\(stdout)"
        let stderrLines = stderr
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        // Prioritize ERROR: lines over WARNING: lines so trailing warnings never hide the root error.
        let errorOnlyLines = stderrLines.filter { $0.hasPrefix("ERROR:") }
        let warningLines = stderrLines.filter { $0.hasPrefix("WARNING:") }
        let chosen = errorOnlyLines.isEmpty ? (warningLines.isEmpty ? stderrLines : warningLines) : errorOnlyLines
        let selectedLines = Array(chosen.suffix(2))
        let message = selectedLines.isEmpty ? "yt-dlp exited with code \(exitCode)" : selectedLines.joined(separator: "\n")

        let lower = combined.lowercased()
        if lower.contains("sign in to confirm")
            || lower.contains("confirm you're not a bot")
            || lower.contains("confirm you\u{2019}re not a bot")
            || lower.contains("login required")
            || lower.contains("authentication required")
            || lower.contains("cookies are no longer valid")
            || lower.contains("cookies have expired")
            || lower.contains("cookie is invalid")
            || lower.contains("private video")
            || lower.contains("members-only")
            || lower.contains("members only")
            || lower.contains("join this channel")
            || lower.contains("channel's members")
            || lower.contains("cookies database")
            || lower.contains("failed to decrypt")
            || lower.contains("cannot decrypt")
            || lower.contains("database is locked")
            || lower.contains("could not copy")
            || (lower.contains("cookie") && (lower.contains("could not find") || lower.contains("permission denied") || lower.contains("operation not permitted")))
        {
            return YtDlpDiagnostic(errorCode: "authentication_required", message: message)
        }
        if lower.contains("requested format is not available") {
            return YtDlpDiagnostic(errorCode: "format_unavailable", message: message)
        }
        if lower.contains("ffmpeg is not installed") || lower.contains("ffprobe and ffmpeg not found") {
            return YtDlpDiagnostic(errorCode: "ffmpeg_not_found", message: message)
        }
        if lower.contains("unable to download webpage") || lower.contains("getaddrinfo failed") || lower.contains("timed out") {
            return YtDlpDiagnostic(errorCode: "network_error", message: message)
        }
        return YtDlpDiagnostic(errorCode: "process_failed", message: message)
    }
}

public enum MetadataInspectionError: Error, Sendable, Equatable, LocalizedError {
    case invalidURL(String)
    case downloaderMissing
    case failed(code: String, message: String)

    public var errorCode: String {
        switch self {
        case .invalidURL: return "invalid_url"
        case .downloaderMissing: return "downloader_not_found"
        case .failed(let code, _): return code
        }
    }

    public var errorDescription: String? {
        switch self {
        case .invalidURL(let url):
            return "Invalid HTTP(S) URL: \(url)"
        case .downloaderMissing:
            return "yt-dlp binary is not available. Run scripts/fetch-binaries.sh or configure it in Settings."
        case .failed(_, let message):
            return message
        }
    }
}

public struct YtDlpMetadataInspector: Sendable {
    private let processRunner: ProcessRunnerProtocol

    public init(processRunner: ProcessRunnerProtocol = POSIXProcessRunner()) {
        self.processRunner = processRunner
    }

    public func inspect(
        url: String,
        toolchain: ResolvedToolchain,
        auth: AuthSettings = AuthSettings(),
        appPaths: AppPaths = .live,
        timeoutSeconds: TimeInterval = 45
    ) async throws -> MediaMetadata {
        let trimmed = url.trimmingCharacters(in: .whitespacesAndNewlines)
        guard URLParser.isValidHTTPURL(trimmed) else {
            throw MetadataInspectionError.invalidURL(trimmed)
        }
        guard let ytDlp = toolchain.ytDlp else {
            throw MetadataInspectionError.downloaderMissing
        }

        let args = YtDlpCommandBuilder.buildInspectArguments(
            url: trimmed,
            auth: auth,
            toolchain: toolchain,
            appPaths: appPaths
        )
        let request = ProcessRequest(executableURL: ytDlp.url, arguments: args, timeoutSeconds: timeoutSeconds)

        let result: ProcessExecutionResult
        do {
            result = try await processRunner.run(request)
        } catch {
            throw MetadataInspectionError.failed(code: "launch_failed", message: error.localizedDescription)
        }

        if result.wasCancelled {
            throw MetadataInspectionError.failed(code: "cancelled", message: "Inspection cancelled")
        }
        if result.didTimeOut {
            throw MetadataInspectionError.failed(code: "timeout", message: "Metadata inspection timed out")
        }
        guard result.exitCode == 0 else {
            let diag = YtDlpDiagnosticClassifier.classifyFailure(
                stderr: result.stderr,
                stdout: result.stdout,
                exitCode: result.exitCode
            )
            throw MetadataInspectionError.failed(code: diag.errorCode, message: diag.message)
        }

        return try Self.decodeMetadata(from: result.stdout, fallbackURL: trimmed)
    }

    public static func decodeMetadata(from stdout: String, fallbackURL: String) throws -> MediaMetadata {
        // Scan lines backwards first so warnings containing '{' before the JSON line never break parsing.
        var parsedObject: [String: Any]?
        for rawLine in stdout.components(separatedBy: .newlines).reversed() {
            let trimmedLine = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmedLine.hasPrefix("{"),
                  let data = trimmedLine.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else { continue }
            parsedObject = obj
            break
        }

        // Fallback for pretty-printed multi-line JSON payloads.
        if parsedObject == nil {
            let trimmed = stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if let jsonStart = trimmed.firstIndex(of: "{"),
               let data = String(trimmed[jsonStart...]).data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            {
                parsedObject = obj
            }
        }

        guard let raw = parsedObject else {
            throw MetadataInspectionError.failed(code: "invalid_metadata", message: "Unable to decode metadata JSON from yt-dlp")
        }

        let type = (raw["_type"] as? String)?.lowercased()
        let entries = raw["entries"] as? [Any]
        let isPlaylist = type == "playlist" || (entries != nil && !(entries?.isEmpty ?? true))

        let rawTitle = (raw["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = rawTitle.isEmpty ? fallbackURL : rawTitle

        let firstEntry = entries?.first as? [String: Any]
        let channelCandidates = [
            raw["channel"] as? String,
            raw["playlist_channel"] as? String,
            firstEntry?["channel"] as? String,
            raw["uploader"] as? String,
            raw["playlist_uploader"] as? String,
            firstEntry?["uploader"] as? String,
        ]
        let channel = channelCandidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "Unknown Channel"

        let authorCandidates = [
            raw["creator"] as? String,
            raw["artist"] as? String,
            raw["uploader"] as? String,
            raw["playlist_uploader"] as? String,
            firstEntry?["creator"] as? String,
            firstEntry?["artist"] as? String,
            firstEntry?["uploader"] as? String,
            channel,
        ]
        let author = authorCandidates
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty })

        let playlistCount: Int? = {
            if let count = raw["playlist_count"] as? Int { return count }
            if let entries { return entries.count }
            return nil
        }()

        let webpageURL = (raw["webpage_url"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let thumbnailURL = (raw["thumbnail"] as? String)
            ?? ((raw["thumbnails"] as? [[String: Any]])?.last?["url"] as? String)

        return MediaMetadata(
            title: title,
            channel: channel,
            author: author,
            playlistTitle: isPlaylist ? title : nil,
            playlistItemCount: isPlaylist ? playlistCount : nil,
            durationSeconds: raw["duration"] as? Double,
            webpageURL: (webpageURL?.isEmpty == false ? webpageURL! : fallbackURL),
            thumbnailURL: thumbnailURL
        )
    }
}
