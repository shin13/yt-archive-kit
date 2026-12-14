// Path: Sources/YTKCore/Runtime/YtDlpUpdater.swift
// Brief: Check GitHub Releases for yt-dlp updates, verify SHA-256 checksums, and atomically install into Application Support.

import CryptoKit
import Foundation

public struct YtDlpReleaseInfo: Sendable, Equatable {
    public let tagName: String
    public let binaryDownloadURL: URL
    public let checksumsDownloadURL: URL

    public init(tagName: String, binaryDownloadURL: URL, checksumsDownloadURL: URL) {
        self.tagName = tagName
        self.binaryDownloadURL = binaryDownloadURL
        self.checksumsDownloadURL = checksumsDownloadURL
    }
}

public struct YtDlpUpdateCheckResult: Sendable, Equatable {
    public let currentVersion: String?
    public let latestVersion: String
    public let release: YtDlpReleaseInfo
    public let updateAvailable: Bool

    public init(
        currentVersion: String?,
        latestVersion: String,
        release: YtDlpReleaseInfo,
        updateAvailable: Bool
    ) {
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.release = release
        self.updateAvailable = updateAvailable
    }
}

public enum YtDlpUpdateError: Error, Sendable, Equatable, LocalizedError {
    case invalidReleasePayload
    case missingAsset(String)
    case missingChecksumEntry
    case checksumMismatch(expected: String, actual: String)
    case verificationFailed(String)
    case networkFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidReleasePayload:
            return "GitHub Releases returned an unexpected payload."
        case .missingAsset(let name):
            return "Official release is missing expected asset: \(name)"
        case .missingChecksumEntry:
            return "SHA2-256SUMS did not include an entry for yt-dlp_macos."
        case .checksumMismatch(let expected, let actual):
            return "SHA-256 verification failed (expected \(expected.prefix(12))…, got \(actual.prefix(12))…)."
        case .verificationFailed(let detail):
            return "Downloaded yt-dlp binary failed smoke check: \(detail)"
        case .networkFailure(let detail):
            return "Network error while checking/updating yt-dlp: \(detail)"
        }
    }
}

public protocol HTTPDataLoader: Sendable {
    func data(from url: URL) async throws -> Data
}

public struct URLSessionDataLoader: HTTPDataLoader {
    public init() {}

    public func data(from url: URL) async throws -> Data {
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("YTK-macOS-App", forHTTPHeaderField: "User-Agent")
        request.timeoutInterval = 120
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, !(200...299).contains(http.statusCode) {
            throw YtDlpUpdateError.networkFailure("HTTP \(http.statusCode) from \(url.host ?? url.absoluteString)")
        }
        return data
    }
}

public struct YtDlpUpdater: Sendable {
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/yt-dlp/yt-dlp/releases/latest")!
    public static let assetName = "yt-dlp_macos"
    public static let checksumAssetName = "SHA2-256SUMS"

    private let appPaths: AppPaths
    private let processRunner: ProcessRunnerProtocol
    private let httpLoader: HTTPDataLoader

    public init(
        appPaths: AppPaths = .live,
        processRunner: ProcessRunnerProtocol = POSIXProcessRunner(),
        httpLoader: HTTPDataLoader = URLSessionDataLoader()
    ) {
        self.appPaths = appPaths
        self.processRunner = processRunner
        self.httpLoader = httpLoader
    }

    public func readVersion(of binaryURL: URL) async -> String? {
        let request = ProcessRequest(executableURL: binaryURL, arguments: ["--version"], timeoutSeconds: 15)
        guard let result = try? await processRunner.run(request), result.exitCode == 0 else {
            return nil
        }
        let version = result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        return version.isEmpty ? nil : version
    }

    public func checkForUpdate(currentBinary: ResolvedBinary?) async throws -> YtDlpUpdateCheckResult {
        let currentVersion: String?
        if let currentBinary {
            currentVersion = await readVersion(of: currentBinary.url)
        } else {
            currentVersion = nil
        }

        let releaseData: Data
        do {
            releaseData = try await httpLoader.data(from: Self.latestReleaseAPI)
        } catch let err as YtDlpUpdateError {
            throw err
        } catch {
            throw YtDlpUpdateError.networkFailure(error.localizedDescription)
        }

        let release = try Self.parseReleaseJSON(releaseData)
        let updateAvailable = Self.isNewer(latest: release.tagName, current: currentVersion)

        return YtDlpUpdateCheckResult(
            currentVersion: currentVersion,
            latestVersion: release.tagName,
            release: release,
            updateAvailable: updateAvailable
        )
    }

    /// Download, SHA-256 verify, smoke-check, and atomically install yt-dlp_macos into Application Support/YTK/bin/yt-dlp.
    public func installUpdate(from release: YtDlpReleaseInfo) async throws -> String {
        let checksumsData: Data
        let binaryData: Data
        do {
            checksumsData = try await httpLoader.data(from: release.checksumsDownloadURL)
            binaryData = try await httpLoader.data(from: release.binaryDownloadURL)
        } catch let err as YtDlpUpdateError {
            throw err
        } catch {
            throw YtDlpUpdateError.networkFailure(error.localizedDescription)
        }

        guard let checksumText = String(data: checksumsData, encoding: .utf8),
              let expectedHash = Self.extractSHA256(forAsset: Self.assetName, from: checksumText)
        else {
            throw YtDlpUpdateError.missingChecksumEntry
        }

        let actualHash = Self.sha256Hex(of: binaryData)
        guard actualHash == expectedHash.lowercased() else {
            throw YtDlpUpdateError.checksumMismatch(expected: expectedHash, actual: actualHash)
        }

        try appPaths.ensureDirectoriesExist()
        let stagingURL = appPaths.managedBinDirectory.appendingPathComponent("yt-dlp.tmp.\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: stagingURL) }

        try binaryData.write(to: stagingURL, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: stagingURL.path)

        guard let installedVersion = await readVersion(of: stagingURL) else {
            throw YtDlpUpdateError.verificationFailed("Binary did not return a valid version string.")
        }

        let destination = appPaths.managedYtDlpBinary
        if FileManager.default.fileExists(atPath: destination.path) {
            _ = try FileManager.default.replaceItemAt(destination, withItemAt: stagingURL)
        } else {
            try FileManager.default.moveItem(at: stagingURL, to: destination)
        }

        return installedVersion
    }

    public func resetToBundled() throws {
        let destination = appPaths.managedYtDlpBinary
        if FileManager.default.fileExists(atPath: destination.path) {
            try FileManager.default.removeItem(at: destination)
        }
    }

    public static func parseReleaseJSON(_ data: Data) throws -> YtDlpReleaseInfo {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = json["tag_name"] as? String,
              let assets = json["assets"] as? [[String: Any]]
        else {
            throw YtDlpUpdateError.invalidReleasePayload
        }

        let allowedHosts: Set<String> = [
            "github.com",
            "objects.githubusercontent.com",
            "release-assets.githubusercontent.com",
        ]

        func findAssetURL(named name: String) -> URL? {
            for asset in assets {
                if (asset["name"] as? String) == name,
                   let rawURL = asset["browser_download_url"] as? String,
                   let url = URL(string: rawURL),
                   url.scheme?.lowercased() == "https",
                   let host = url.host?.lowercased(),
                   allowedHosts.contains(host)
                {
                    return url
                }
            }
            return nil
        }

        guard let binaryURL = findAssetURL(named: assetName) else {
            throw YtDlpUpdateError.missingAsset(assetName)
        }
        guard let checksumURL = findAssetURL(named: checksumAssetName) else {
            throw YtDlpUpdateError.missingAsset(checksumAssetName)
        }

        return YtDlpReleaseInfo(
            tagName: tagName.trimmingCharacters(in: .whitespacesAndNewlines),
            binaryDownloadURL: binaryURL,
            checksumsDownloadURL: checksumURL
        )
    }

    public static func extractSHA256(forAsset name: String, from checksumFile: String) -> String? {
        for rawLine in checksumFile.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let tokens = trimmed.split(whereSeparator: { $0.isWhitespace })
            if tokens.count >= 2 {
                let candidate = String(tokens[1]).trimmingCharacters(in: CharacterSet(charactersIn: "*"))
                if candidate == name {
                    return String(tokens[0]).lowercased()
                }
            }
        }
        return nil
    }

    public static func sha256Hex(of data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func isNewer(latest: String, current: String?) -> Bool {
        guard let current, !current.isEmpty else { return true }
        let cleanLatest = latest.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanCurrent = current.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanLatest.compare(cleanCurrent, options: .numeric) == .orderedDescending
    }
}
