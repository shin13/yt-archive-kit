// Path: Sources/YTKCore/Runtime/AppUpdateChecker.swift
// Brief: Check GitHub Releases for newer YTK.app versions using SemVer comparison and trusted HTTPS URL validation.

import Foundation

public struct AppReleaseInfo: Sendable, Equatable {
    public let tagName: String
    public let version: String
    public let releasePageURL: URL

    public init(tagName: String, version: String, releasePageURL: URL) {
        self.tagName = tagName
        self.version = version
        self.releasePageURL = releasePageURL
    }
}

public struct AppUpdateCheckResult: Sendable, Equatable {
    public let currentVersion: String
    public let latestVersion: String
    public let release: AppReleaseInfo
    public let updateAvailable: Bool

    public init(
        currentVersion: String,
        latestVersion: String,
        release: AppReleaseInfo,
        updateAvailable: Bool
    ) {
        self.currentVersion = currentVersion
        self.latestVersion = latestVersion
        self.release = release
        self.updateAvailable = updateAvailable
    }
}

public enum AppUpdateError: Error, Sendable, Equatable, LocalizedError {
    case invalidReleasePayload
    case untrustedReleaseURL
    case networkFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidReleasePayload:
            return "GitHub Releases returned an unexpected payload for YTK."
        case .untrustedReleaseURL:
            return "Release payload contained an untrusted download page URL."
        case .networkFailure(let detail):
            return "Network error while checking YTK updates: \(detail)"
        }
    }
}

public struct AppUpdateChecker: Sendable {
    public static let latestReleaseAPI = URL(string: "https://api.github.com/repos/shin13/yt-archive-kit/releases/latest")!
    public static let allowedReleaseHost = "github.com"
    public static let allowedReleasePathPrefix = "/shin13/yt-archive-kit/releases/"

    private let httpLoader: HTTPDataLoader

    public init(httpLoader: HTTPDataLoader = URLSessionDataLoader()) {
        self.httpLoader = httpLoader
    }

    public static func currentAppVersion(bundle: Bundle = .main) -> String {
        if let raw = bundle.infoDictionary?["CFBundleShortVersionString"] as? String {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return trimmed
            }
        }
        return "dev"
    }

    public func checkForUpdate(
        currentVersion: String = AppUpdateChecker.currentAppVersion()
    ) async throws -> AppUpdateCheckResult {
        let data: Data
        do {
            data = try await httpLoader.data(from: Self.latestReleaseAPI)
        } catch let err as AppUpdateError {
            throw err
        } catch {
            throw AppUpdateError.networkFailure(error.localizedDescription)
        }

        let release = try Self.parseReleaseJSON(data)
        let updateAvailable = Self.isNewer(latest: release.version, current: currentVersion)

        return AppUpdateCheckResult(
            currentVersion: currentVersion,
            latestVersion: release.version,
            release: release,
            updateAvailable: updateAvailable
        )
    }

    public static func parseReleaseJSON(_ data: Data) throws -> AppReleaseInfo {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTag = json["tag_name"] as? String,
              let rawHTMLURL = json["html_url"] as? String
        else {
            throw AppUpdateError.invalidReleasePayload
        }

        let isDraft = (json["draft"] as? Bool) ?? false
        let isPrerelease = (json["prerelease"] as? Bool) ?? false
        guard !isDraft, !isPrerelease else {
            throw AppUpdateError.invalidReleasePayload
        }

        let tagName = rawTag.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = normalizedVersion(tagName)
        guard !tagName.isEmpty, SemVer.parse(version) != nil else {
            throw AppUpdateError.invalidReleasePayload
        }

        guard let url = URL(string: rawHTMLURL.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == allowedReleaseHost,
              url.path.hasPrefix(allowedReleasePathPrefix)
        else {
            throw AppUpdateError.untrustedReleaseURL
        }

        return AppReleaseInfo(tagName: tagName, version: version, releasePageURL: url)
    }

    public static func normalizedVersion(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    public static func isNewer(latest: String, current: String) -> Bool {
        guard let latestSemVer = SemVer.parse(normalizedVersion(latest)),
              let currentSemVer = SemVer.parse(normalizedVersion(current))
        else {
            // Non-SemVer dev builds (e.g. swift run) should not trigger spurious update prompts.
            return false
        }
        return latestSemVer > currentSemVer
    }
}

private struct SemVer: Comparable {
    let major: Int
    let minor: Int
    let patch: Int
    let prerelease: [String]

    static func parse(_ raw: String) -> SemVer? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Strip build metadata (+...) if present.
        let withoutBuild = trimmed.split(separator: "+", maxSplits: 1).first.map(String.init) ?? trimmed
        let dashParts = withoutBuild.split(separator: "-", maxSplits: 1)
        let coreParts = dashParts[0].split(separator: ".")
        guard coreParts.count == 3,
              let major = Int(coreParts[0]), major >= 0,
              let minor = Int(coreParts[1]), minor >= 0,
              let patch = Int(coreParts[2]), patch >= 0
        else {
            return nil
        }

        let prerelease: [String]
        if dashParts.count == 2 {
            let ids = dashParts[1].split(separator: ".").map(String.init)
            guard !ids.isEmpty else { return nil }
            prerelease = ids
        } else {
            prerelease = []
        }

        return SemVer(major: major, minor: minor, patch: patch, prerelease: prerelease)
    }

    static func < (lhs: SemVer, rhs: SemVer) -> Bool {
        if lhs.major != rhs.major { return lhs.major < rhs.major }
        if lhs.minor != rhs.minor { return lhs.minor < rhs.minor }
        if lhs.patch != rhs.patch { return lhs.patch < rhs.patch }

        // Per SemVer 2.0.0: a release without prerelease identifiers has higher precedence than one with them.
        if lhs.prerelease.isEmpty && rhs.prerelease.isEmpty { return false }
        if lhs.prerelease.isEmpty { return false }
        if rhs.prerelease.isEmpty { return true }

        let count = min(lhs.prerelease.count, rhs.prerelease.count)
        for idx in 0..<count {
            let a = lhs.prerelease[idx]
            let b = rhs.prerelease[idx]
            if a == b { continue }
            switch (Int(a), Int(b)) {
            case let (ai?, bi?):
                return ai < bi
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            case (.none, .none):
                return a < b
            }
        }
        return lhs.prerelease.count < rhs.prerelease.count
    }
}
