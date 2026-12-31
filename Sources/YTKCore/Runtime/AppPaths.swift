// Path: Sources/YTKCore/Runtime/AppPaths.swift
// Brief: Centralize standard macOS Application Support and default media paths for YTK.

import Foundation

public struct AppPaths: Sendable, Equatable {
    public let appSupportDirectory: URL

    public static var defaultVideoRootPath: String {
        "~/Movies/YTK"
    }

    public static var defaultAudioRootPath: String {
        "~/Music/YTK"
    }

    public static var live: AppPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support", isDirectory: true)
        return AppPaths(appSupportDirectory: base.appendingPathComponent("YTK", isDirectory: true))
    }

    public init(appSupportDirectory: URL) {
        self.appSupportDirectory = appSupportDirectory
    }

    public var managedBinDirectory: URL {
        appSupportDirectory.appendingPathComponent("bin", isDirectory: true)
    }

    public var managedYtDlpBinary: URL {
        managedBinDirectory.appendingPathComponent("yt-dlp")
    }

    public var historyFile: URL {
        appSupportDirectory.appendingPathComponent("history.jsonl")
    }

    public var queueFile: URL {
        appSupportDirectory.appendingPathComponent("queue.json")
    }

    public var watchlistFile: URL {
        appSupportDirectory.appendingPathComponent("watchlist.json")
    }

    public var settingsFile: URL {
        appSupportDirectory.appendingPathComponent("settings.json")
    }

    public var sessionCookiesFile: URL {
        appSupportDirectory.appendingPathComponent("session-cookies.txt")
    }

    public func archiveIndexFile(for preset: ArchivePreset) -> URL {
        appSupportDirectory.appendingPathComponent("archive-\(preset.rawValue).txt")
    }

    public func ensureDirectoriesExist() throws {
        let fm = FileManager.default
        try fm.createDirectory(
            at: appSupportDirectory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try? fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: appSupportDirectory.path)
        try fm.createDirectory(at: managedBinDirectory, withIntermediateDirectories: true)
    }
}
