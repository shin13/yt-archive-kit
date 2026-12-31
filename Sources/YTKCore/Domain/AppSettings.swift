// Path: Sources/YTKCore/Domain/AppSettings.swift
// Brief: Define persistent user settings for output folders, formats, subtitles, opt-in authentication, and updates.

import Foundation

public enum AppLanguage: String, Codable, Sendable, CaseIterable, Identifiable {
    case zhHant = "zh-Hant"
    case en = "en"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zhHant: return "繁體中文"
        case .en: return "English"
        }
    }
}

public enum AppearanceMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    public var next: AppearanceMode {
        switch self {
        case .system: return .light
        case .light: return .dark
        case .dark: return .system
        }
    }
}

public enum CookieSourceMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case none
    case appSession = "app_session"
    case browser
    case file

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .none: return "None"
        case .appSession: return "YouTube Login"
        case .browser: return "Browser"
        case .file: return "Cookies File"
        }
    }
}

public enum SupportedBrowser: String, Codable, Sendable, CaseIterable, Identifiable {
    case chrome
    case firefox
    case safari
    case brave
    case edge
    case vivaldi
    case opera
    case chromium

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .chrome: return "Google Chrome"
        case .firefox: return "Firefox"
        case .safari: return "Safari"
        case .brave: return "Brave"
        case .edge: return "Microsoft Edge"
        case .vivaldi: return "Vivaldi"
        case .opera: return "Opera"
        case .chromium: return "Chromium"
        }
    }

    public var macOSPermissionHint: String {
        switch self {
        case .firefox:
            return "Firefox stores cookies unencrypted and typically works without extra macOS prompts."
        case .safari:
            return "Safari requires granting Full Disk Access to YTK in System Settings → Privacy & Security."
        case .chrome, .brave, .edge, .vivaldi, .opera, .chromium:
            return "macOS may ask once for Keychain permission to decrypt Chromium browser cookies."
        }
    }
}

public struct AuthSettings: Codable, Sendable, Equatable {
    public var mode: CookieSourceMode
    public var browser: SupportedBrowser
    public var browserProfile: String
    public var cookieFilePath: String

    public init(
        mode: CookieSourceMode = .none,
        browser: SupportedBrowser = .chrome,
        browserProfile: String = "",
        cookieFilePath: String = ""
    ) {
        self.mode = mode
        self.browser = browser
        self.browserProfile = browserProfile
        self.cookieFilePath = cookieFilePath
    }

    /// Return safe yt-dlp authentication arguments for the configured opt-in source.
    public func ytDlpArguments(appPaths: AppPaths = .live, targetURL: String? = nil) -> [String] {
        guard mode != .none else { return [] }
        if let targetURL {
            guard let components = URLComponents(string: targetURL),
                  components.scheme?.lowercased() == "https",
                  NetscapeCookieFormatter.isYouTubeHost(components.host ?? "")
            else {
                // Never send cookies over cleartext HTTP or to non-YouTube domains.
                return []
            }
        }
        switch mode {
        case .none:
            return []
        case .appSession:
            let path = appPaths.sessionCookiesFile.path
            guard FileManager.default.fileExists(atPath: path) else { return [] }
            return ["--cookies=\(path)"]
        case .browser:
            let rawProfile = browserProfile.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedProfile = rawProfile.hasPrefix("~")
                ? (rawProfile as NSString).expandingTildeInPath
                : rawProfile
            let spec = resolvedProfile.isEmpty ? browser.rawValue : "\(browser.rawValue):\(resolvedProfile)"
            return ["--cookies-from-browser", spec]
        case .file:
            let trimmed = cookieFilePath.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return [] }
            let expanded = (trimmed as NSString).expandingTildeInPath
            return ["--cookies=\(expanded)"]
        }
    }
}

public enum MP3AudioQuality: String, Codable, Sendable, CaseIterable, Identifiable {
    case bestVBR = "0"
    case kbps320 = "320K"
    case kbps256 = "256K"
    case kbps192 = "192K"
    case kbps128 = "128K"

    public var id: String { rawValue }

    /// Exact value passed to `yt-dlp --audio-quality`.
    public var ytDlpArgument: String { rawValue }

    /// Short quality tag appended to saved MP3 filenames (e.g., "VBR", "320k", "192k").
    public var filenameTag: String {
        switch self {
        case .bestVBR: return "VBR"
        case .kbps320: return "320k"
        case .kbps256: return "256k"
        case .kbps192: return "192k"
        case .kbps128: return "128k"
        }
    }
}

public enum SubtitleOutputMode: String, Codable, Sendable, CaseIterable, Identifiable {
    case embedOnly = "embed_only"
    case embedAndKeepSRT = "embed_and_keep_srt"
    case standaloneSRTOnly = "standalone_srt_only"

    public var id: String { rawValue }
}

public struct SubtitleSettings: Codable, Sendable, Equatable {
    public var enabled: Bool
    public var languages: [String]
    public var outputMode: SubtitleOutputMode
    public var includeAutoGenerated: Bool

    public var embed: Bool {
        get { outputMode != .standaloneSRTOnly }
        set {
            if newValue {
                if outputMode == .standaloneSRTOnly {
                    outputMode = .embedOnly
                }
            } else {
                outputMode = .standaloneSRTOnly
            }
        }
    }

    public init(
        enabled: Bool = true,
        languages: [String] = ["zh-TW", "en.*"],
        outputMode: SubtitleOutputMode = .embedOnly,
        includeAutoGenerated: Bool = false
    ) {
        self.enabled = enabled
        self.languages = languages
        self.outputMode = outputMode
        self.includeAutoGenerated = includeAutoGenerated
    }

    public init(
        enabled: Bool = true,
        languages: [String] = ["zh-TW", "en.*"],
        embed: Bool,
        includeAutoGenerated: Bool = false
    ) {
        self.init(
            enabled: enabled,
            languages: languages,
            outputMode: embed ? .embedOnly : .standaloneSRTOnly,
            includeAutoGenerated: includeAutoGenerated
        )
    }

    private enum CodingKeys: String, CodingKey {
        case enabled
        case languages
        case outputMode
        case includeAutoGenerated
        case embed // Legacy key fallback for seamless upgrade from v1.0/v1.1 settings.json
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.languages = try container.decodeIfPresent([String].self, forKey: .languages) ?? ["zh-TW", "en.*"]
        if let decodedMode = try container.decodeIfPresent(SubtitleOutputMode.self, forKey: .outputMode) {
            self.outputMode = decodedMode
        } else if let legacyEmbed = try container.decodeIfPresent(Bool.self, forKey: .embed) {
            self.outputMode = legacyEmbed ? .embedOnly : .standaloneSRTOnly
        } else {
            self.outputMode = .embedOnly
        }
        self.includeAutoGenerated = try container.decodeIfPresent(Bool.self, forKey: .includeAutoGenerated) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(enabled, forKey: .enabled)
        try container.encode(languages, forKey: .languages)
        try container.encode(outputMode, forKey: .outputMode)
        try container.encode(includeAutoGenerated, forKey: .includeAutoGenerated)
    }

    public var languageSpec: String {
        let cleaned = languages
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return cleaned.isEmpty ? "zh-TW,en.*" : cleaned.joined(separator: ",")
    }
}

public struct ArchivalSettings: Codable, Sendable, Equatable {
    public var saveDescription: Bool
    public var saveInfoJSON: Bool
    public var saveThumbnail: Bool

    public init(
        saveDescription: Bool = false,
        saveInfoJSON: Bool = false,
        saveThumbnail: Bool = false
    ) {
        self.saveDescription = saveDescription
        self.saveInfoJSON = saveInfoJSON
        self.saveThumbnail = saveThumbnail
    }

    private enum CodingKeys: String, CodingKey {
        case saveDescription
        case saveInfoJSON
        case saveThumbnail
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.saveDescription = try container.decodeIfPresent(Bool.self, forKey: .saveDescription) ?? false
        self.saveInfoJSON = try container.decodeIfPresent(Bool.self, forKey: .saveInfoJSON) ?? false
        self.saveThumbnail = try container.decodeIfPresent(Bool.self, forKey: .saveThumbnail) ?? false
    }

    public var hasAnyEnabled: Bool {
        saveDescription || saveInfoJSON || saveThumbnail
    }
}

public struct AppSettings: Codable, Sendable, Equatable {
    public static let minConcurrency = 1
    public static let maxConcurrency = 4

    public var videoOutputRoot: String
    public var audioOutputRoot: String
    public var defaultSelection: VariantSelection
    public var mp3AudioQuality: MP3AudioQuality
    public var maxConcurrentDownloads: Int
    public var subtitles: SubtitleSettings
    public var archival: ArchivalSettings
    public var auth: AuthSettings
    public var language: AppLanguage
    public var appearance: AppearanceMode
    public var gentlePacingEnabled: Bool
    public var checkAppUpdatesOnLaunch: Bool
    public var checkYtDlpUpdatesOnLaunch: Bool
    public var notifyOnBackgroundCompletion: Bool
    public var customYtDlpPath: String
    public var customFFmpegDirectory: String
    public var downloadTimeoutSeconds: Int

    public init(
        videoOutputRoot: String = AppPaths.defaultVideoRootPath,
        audioOutputRoot: String = AppPaths.defaultAudioRootPath,
        defaultSelection: VariantSelection = VariantSelection(includeAudio: false, videoQuality: .p1080),
        mp3AudioQuality: MP3AudioQuality = .bestVBR,
        maxConcurrentDownloads: Int = 2,
        subtitles: SubtitleSettings = SubtitleSettings(),
        archival: ArchivalSettings = ArchivalSettings(),
        auth: AuthSettings = AuthSettings(),
        language: AppLanguage = .zhHant,
        appearance: AppearanceMode = .system,
        gentlePacingEnabled: Bool = false,
        checkAppUpdatesOnLaunch: Bool = false,
        checkYtDlpUpdatesOnLaunch: Bool = false,
        notifyOnBackgroundCompletion: Bool = true,
        customYtDlpPath: String = "",
        customFFmpegDirectory: String = "",
        downloadTimeoutSeconds: Int = 3600
    ) {
        self.videoOutputRoot = videoOutputRoot
        self.audioOutputRoot = audioOutputRoot
        self.defaultSelection = defaultSelection
        self.mp3AudioQuality = mp3AudioQuality
        self.maxConcurrentDownloads = min(max(maxConcurrentDownloads, Self.minConcurrency), Self.maxConcurrency)
        self.subtitles = subtitles
        self.archival = archival
        self.auth = auth
        self.language = language
        self.appearance = appearance
        self.gentlePacingEnabled = gentlePacingEnabled
        self.checkAppUpdatesOnLaunch = checkAppUpdatesOnLaunch
        self.checkYtDlpUpdatesOnLaunch = checkYtDlpUpdatesOnLaunch
        self.notifyOnBackgroundCompletion = notifyOnBackgroundCompletion
        self.customYtDlpPath = customYtDlpPath
        self.customFFmpegDirectory = customFFmpegDirectory
        self.downloadTimeoutSeconds = max(downloadTimeoutSeconds, 60)
    }

    private enum CodingKeys: String, CodingKey {
        case videoOutputRoot
        case audioOutputRoot
        case defaultSelection
        case mp3AudioQuality
        case maxConcurrentDownloads
        case subtitles
        case archival
        case auth
        case cookieFilePath // Legacy key fallback for seamless upgrade
        case language
        case appearance
        case gentlePacingEnabled
        case checkAppUpdatesOnLaunch
        case checkYtDlpUpdatesOnLaunch
        case notifyOnBackgroundCompletion
        case customYtDlpPath
        case customFFmpegDirectory
        case downloadTimeoutSeconds
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.videoOutputRoot = try container.decodeIfPresent(String.self, forKey: .videoOutputRoot) ?? AppPaths.defaultVideoRootPath
        self.audioOutputRoot = try container.decodeIfPresent(String.self, forKey: .audioOutputRoot) ?? AppPaths.defaultAudioRootPath
        self.defaultSelection = try container.decodeIfPresent(VariantSelection.self, forKey: .defaultSelection)
            ?? VariantSelection(includeAudio: false, videoQuality: .p1080)
        self.mp3AudioQuality = try container.decodeIfPresent(MP3AudioQuality.self, forKey: .mp3AudioQuality) ?? .bestVBR
        let rawConcurrency = try container.decodeIfPresent(Int.self, forKey: .maxConcurrentDownloads) ?? 2
        self.maxConcurrentDownloads = min(max(rawConcurrency, Self.minConcurrency), Self.maxConcurrency)
        self.subtitles = try container.decodeIfPresent(SubtitleSettings.self, forKey: .subtitles) ?? SubtitleSettings()
        self.archival = try container.decodeIfPresent(ArchivalSettings.self, forKey: .archival) ?? ArchivalSettings()

        if let decodedAuth = try container.decodeIfPresent(AuthSettings.self, forKey: .auth) {
            self.auth = decodedAuth
        } else if let legacyCookie = try container.decodeIfPresent(String.self, forKey: .cookieFilePath),
                  !legacyCookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            self.auth = AuthSettings(mode: .file, cookieFilePath: legacyCookie)
        } else {
            self.auth = AuthSettings()
        }

        self.language = try container.decodeIfPresent(AppLanguage.self, forKey: .language) ?? .zhHant
        self.appearance = try container.decodeIfPresent(AppearanceMode.self, forKey: .appearance) ?? .system
        self.gentlePacingEnabled = try container.decodeIfPresent(Bool.self, forKey: .gentlePacingEnabled) ?? false
        self.checkAppUpdatesOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .checkAppUpdatesOnLaunch) ?? false
        self.checkYtDlpUpdatesOnLaunch = try container.decodeIfPresent(Bool.self, forKey: .checkYtDlpUpdatesOnLaunch) ?? false
        self.notifyOnBackgroundCompletion = try container.decodeIfPresent(Bool.self, forKey: .notifyOnBackgroundCompletion) ?? true
        self.customYtDlpPath = try container.decodeIfPresent(String.self, forKey: .customYtDlpPath) ?? ""
        self.customFFmpegDirectory = try container.decodeIfPresent(String.self, forKey: .customFFmpegDirectory) ?? ""
        let rawTimeout = try container.decodeIfPresent(Int.self, forKey: .downloadTimeoutSeconds) ?? 3600
        self.downloadTimeoutSeconds = max(rawTimeout, 60)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(videoOutputRoot, forKey: .videoOutputRoot)
        try container.encode(audioOutputRoot, forKey: .audioOutputRoot)
        try container.encode(defaultSelection, forKey: .defaultSelection)
        try container.encode(mp3AudioQuality, forKey: .mp3AudioQuality)
        try container.encode(maxConcurrentDownloads, forKey: .maxConcurrentDownloads)
        try container.encode(subtitles, forKey: .subtitles)
        try container.encode(archival, forKey: .archival)
        try container.encode(auth, forKey: .auth)
        try container.encode(language, forKey: .language)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(gentlePacingEnabled, forKey: .gentlePacingEnabled)
        try container.encode(checkAppUpdatesOnLaunch, forKey: .checkAppUpdatesOnLaunch)
        try container.encode(checkYtDlpUpdatesOnLaunch, forKey: .checkYtDlpUpdatesOnLaunch)
        try container.encode(notifyOnBackgroundCompletion, forKey: .notifyOnBackgroundCompletion)
        try container.encode(customYtDlpPath, forKey: .customYtDlpPath)
        try container.encode(customFFmpegDirectory, forKey: .customFFmpegDirectory)
        try container.encode(downloadTimeoutSeconds, forKey: .downloadTimeoutSeconds)
    }

    public var effectiveMaxConcurrentDownloads: Int {
        gentlePacingEnabled ? 1 : maxConcurrentDownloads
    }

    public func outputRoot(for mode: ArchiveMode) -> URL {
        let raw = (mode == .video ? videoOutputRoot : audioOutputRoot)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let effective = raw.isEmpty
            ? (mode == .video ? AppPaths.defaultVideoRootPath : AppPaths.defaultAudioRootPath)
            : raw
        return URL(fileURLWithPath: (effective as NSString).expandingTildeInPath, isDirectory: true)
    }
}
