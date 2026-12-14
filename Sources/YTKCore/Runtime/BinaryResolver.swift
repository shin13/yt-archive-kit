// Path: Sources/YTKCore/Runtime/BinaryResolver.swift
// Brief: Resolve self-contained yt-dlp and ffmpeg binaries across managed updates, app bundle, and dev locations.

import Foundation

public enum BinarySource: String, Sendable, Equatable {
    case custom
    case managedUpdate = "managed_update"
    case appBundle = "app_bundle"
    case vendorDev = "vendor_dev"
    case systemFallback = "system_fallback"

    public var displayName: String {
        switch self {
        case .custom: return "Custom Path"
        case .managedUpdate: return "Updated (Application Support)"
        case .appBundle: return "Bundled in YTK.app"
        case .vendorDev: return "Local Vendor (Dev)"
        case .systemFallback: return "System (Homebrew/PATH)"
        }
    }
}

public struct ResolvedBinary: Sendable, Equatable {
    public let url: URL
    public let source: BinarySource

    public init(url: URL, source: BinarySource) {
        self.url = url
        self.source = source
    }
}

public struct ResolvedToolchain: Sendable, Equatable {
    public let ytDlp: ResolvedBinary?
    public let ffmpeg: ResolvedBinary?
    public let ffprobe: ResolvedBinary?
    public let quickJS: ResolvedBinary?

    public var ffmpegDirectory: URL? {
        ffmpeg?.url.deletingLastPathComponent()
    }

    public init(
        ytDlp: ResolvedBinary?,
        ffmpeg: ResolvedBinary?,
        ffprobe: ResolvedBinary?,
        quickJS: ResolvedBinary? = nil
    ) {
        self.ytDlp = ytDlp
        self.ffmpeg = ffmpeg
        self.ffprobe = ffprobe
        self.quickJS = quickJS
    }
}

public struct BinaryResolver: Sendable {
    public let appPaths: AppPaths
    public let bundleResourceURL: URL?
    public let vendorBinDirectory: URL?
    public let allowSystemFallback: Bool

    public init(
        appPaths: AppPaths = .live,
        bundleResourceURL: URL? = Bundle.main.resourceURL,
        vendorBinDirectory: URL? = nil,
        allowSystemFallback: Bool = true
    ) {
        self.appPaths = appPaths
        self.bundleResourceURL = bundleResourceURL
        self.vendorBinDirectory = vendorBinDirectory
        self.allowSystemFallback = allowSystemFallback
    }

    public func resolveToolchain(settings: AppSettings) -> ResolvedToolchain {
        ResolvedToolchain(
            ytDlp: resolveYtDlp(customPath: settings.customYtDlpPath),
            ffmpeg: resolveTool(name: "ffmpeg", customDirectory: settings.customFFmpegDirectory),
            ffprobe: resolveTool(name: "ffprobe", customDirectory: settings.customFFmpegDirectory),
            quickJS: resolveTool(name: "qjs")
        )
    }

    public func resolveYtDlp(customPath: String = "") -> ResolvedBinary? {
        let trimmed = customPath.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let url = URL(fileURLWithPath: (trimmed as NSString).expandingTildeInPath)
            if isExecutable(url) {
                return ResolvedBinary(url: url, source: .custom)
            }
        }

        if isExecutable(appPaths.managedYtDlpBinary) {
            return ResolvedBinary(url: appPaths.managedYtDlpBinary, source: .managedUpdate)
        }

        if let bundled = bundleBinDirectory?.appendingPathComponent("yt-dlp"), isExecutable(bundled) {
            return ResolvedBinary(url: bundled, source: .appBundle)
        }

        if let vendor = resolvedVendorBinDirectory?.appendingPathComponent("yt-dlp"), isExecutable(vendor) {
            return ResolvedBinary(url: vendor, source: .vendorDev)
        }

        if allowSystemFallback, let system = findInSystemLocations(name: "yt-dlp") {
            return ResolvedBinary(url: system, source: .systemFallback)
        }

        return nil
    }

    public func resolveTool(name: String, customDirectory: String = "") -> ResolvedBinary? {
        let trimmed = customDirectory.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let expanded = (trimmed as NSString).expandingTildeInPath
            let candidate = URL(fileURLWithPath: expanded, isDirectory: true).appendingPathComponent(name)
            if isExecutable(candidate) {
                return ResolvedBinary(url: candidate, source: .custom)
            }
            let direct = URL(fileURLWithPath: expanded)
            if direct.lastPathComponent == name && isExecutable(direct) {
                return ResolvedBinary(url: direct, source: .custom)
            }
        }

        if let bundled = bundleBinDirectory?.appendingPathComponent(name), isExecutable(bundled) {
            return ResolvedBinary(url: bundled, source: .appBundle)
        }

        if let vendor = resolvedVendorBinDirectory?.appendingPathComponent(name), isExecutable(vendor) {
            return ResolvedBinary(url: vendor, source: .vendorDev)
        }

        if allowSystemFallback, let system = findInSystemLocations(name: name) {
            return ResolvedBinary(url: system, source: .systemFallback)
        }

        return nil
    }

    private var bundleBinDirectory: URL? {
        bundleResourceURL?.appendingPathComponent("bin", isDirectory: true)
    }

    private var resolvedVendorBinDirectory: URL? {
        if let vendorBinDirectory {
            return vendorBinDirectory
        }
        #if DEBUG
        let cwd = URL(fileURLWithPath: FileManager.default.currentDirectoryPath, isDirectory: true)
        return cwd.appendingPathComponent("vendor/bin", isDirectory: true)
        #else
        return nil
        #endif
    }

    private func findInSystemLocations(name: String) -> URL? {
        let candidates = [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
        ]
        for path in candidates {
            let url = URL(fileURLWithPath: path)
            if isExecutable(url) {
                return url
            }
        }
        return nil
    }

    private func isExecutable(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory),
              !isDirectory.boolValue
        else {
            return false
        }
        return FileManager.default.isExecutableFile(atPath: url.path)
    }
}
