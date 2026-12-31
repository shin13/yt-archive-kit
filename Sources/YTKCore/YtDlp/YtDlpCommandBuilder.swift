// Path: Sources/YTKCore/YtDlp/YtDlpCommandBuilder.swift
// Brief: Construct safe, isolated yt-dlp argument lists with --ignore-config, --, JSON item events, and filename trimming.

import Foundation

public struct ArchiveExecutionPlan: Sendable, Equatable {
    public let url: String
    public let preset: ArchivePreset
    public let isPlaylist: Bool
    public let outputRoot: URL
    public let archiveIndexFile: URL?
    public let replaceExisting: Bool
    public let includeArchivalExtras: Bool
    public let settings: AppSettings
    public let toolchain: ResolvedToolchain

    public init(
        url: String,
        preset: ArchivePreset,
        isPlaylist: Bool,
        outputRoot: URL,
        archiveIndexFile: URL? = nil,
        replaceExisting: Bool = false,
        includeArchivalExtras: Bool = true,
        settings: AppSettings,
        toolchain: ResolvedToolchain
    ) {
        self.url = url
        self.preset = preset
        self.isPlaylist = isPlaylist
        self.outputRoot = outputRoot
        self.archiveIndexFile = archiveIndexFile
        self.replaceExisting = replaceExisting
        self.includeArchivalExtras = includeArchivalExtras
        self.settings = settings
        self.toolchain = toolchain
    }
}

public enum YtDlpCommandBuilder {
    public static let progressPrefix = "YTK_PROGRESS\t"
    public static let itemStartPrefix = "YTK_ITEM_START\t"
    public static let itemDonePrefix = "YTK_ITEM_DONE\t"

    public static func buildInspectArguments(
        url: String,
        auth: AuthSettings = AuthSettings(),
        toolchain: ResolvedToolchain? = nil,
        appPaths: AppPaths = .live
    ) -> [String] {
        var args = [
            "--ignore-config",
            "--no-color",
            "--dump-single-json",
            "--flat-playlist",
            "--no-download",
            "--no-warnings",
            "--no-progress",
        ]
        if let qjs = toolchain?.quickJS {
            args.append(contentsOf: ["--js-runtimes", "quickjs:\(qjs.url.path)"])
        }
        args.append(contentsOf: auth.ytDlpArguments(appPaths: appPaths, targetURL: url))
        args.append("--")
        args.append(url)
        return args
    }

    public static func buildWatchlistFetchArguments(
        url: String,
        maxItems: Int,
        auth: AuthSettings = AuthSettings(),
        toolchain: ResolvedToolchain? = nil,
        appPaths: AppPaths = .live
    ) -> [String] {
        let clampedMax = min(max(maxItems, 1), 200)
        var args = [
            "--ignore-config",
            "--no-color",
            "--dump-single-json",
            "--flat-playlist",
            "--no-download",
            "--no-warnings",
            "--no-progress",
            "--playlist-end", String(clampedMax),
        ]
        if let qjs = toolchain?.quickJS {
            args.append(contentsOf: ["--js-runtimes", "quickjs:\(qjs.url.path)"])
        }
        args.append(contentsOf: auth.ytDlpArguments(appPaths: appPaths, targetURL: url))
        args.append("--")
        args.append(url)
        return args
    }

    public static func sanitizeSearchQuery(_ rawQuery: String) -> String {
        let collapsed = rawQuery
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed
    }

    public static func buildYouTubeSearchArguments(
        query: String,
        limit: Int = 10,
        toolchain: ResolvedToolchain? = nil
    ) -> [String] {
        let clampedLimit = min(max(limit, 1), 25)
        let sanitized = sanitizeSearchQuery(query)
        var args = [
            "--ignore-config",
            "--no-color",
            "--dump-single-json",
            "--flat-playlist",
            "--no-download",
            "--no-warnings",
            "--no-progress",
        ]
        if let qjs = toolchain?.quickJS {
            args.append(contentsOf: ["--js-runtimes", "quickjs:\(qjs.url.path)"])
        }
        // Intentionally omit user auth cookies on public ytsearch queries to avoid unnecessary 429/account-risk exposure.
        args.append("--")
        args.append("ytsearch\(clampedLimit):\(sanitized)")
        return args
    }

    public static func buildArchiveArguments(
        plan: ArchiveExecutionPlan,
        appPaths: AppPaths = .live
    ) -> [String] {
        var args: [String] = [
            "--ignore-config",
            "--no-color",
        ]

        if let ffmpegDir = plan.toolchain.ffmpegDirectory {
            args.append(contentsOf: ["--ffmpeg-location", ffmpegDir.path])
        }
        if let qjs = plan.toolchain.quickJS {
            args.append(contentsOf: ["--js-runtimes", "quickjs:\(qjs.url.path)"])
        }

        switch plan.preset {
        case .video720p:
            args.append(contentsOf: videoArguments(maxHeight: 720, subtitles: plan.settings.subtitles))
        case .video1080p:
            args.append(contentsOf: videoArguments(maxHeight: 1080, subtitles: plan.settings.subtitles))
        case .audioMP3:
            args.append(contentsOf: [
                "-f", "bestaudio/best",
                "--extract-audio",
                "--audio-format", "mp3",
                "--audio-quality", plan.settings.mp3AudioQuality.ytDlpArgument,
                "--embed-thumbnail",
                "--add-metadata",
            ])
        }

        // Pass base directory via -P so literal '%' characters in user folder names are never interpreted as template specs.
        args.append(contentsOf: [
            "-P", plan.outputRoot.path,
            "-o", relativeOutputTemplate(
                isPlaylist: plan.isPlaylist,
                preset: plan.preset,
                mp3AudioQuality: plan.settings.mp3AudioQuality
            ),
            "--trim-filenames", "200",
        ])

        if plan.preset.mode == .video, plan.includeArchivalExtras, plan.settings.archival.hasAnyEnabled {
            let sidecarTemplate = relativeOutputTemplate(isPlaylist: plan.isPlaylist, preset: nil)
            // Keep playlist folders tidy by writing sidecars per video only, not extra playlist-level metafiles.
            args.append("--no-write-playlist-metafiles")
            if plan.settings.archival.saveDescription {
                args.append(contentsOf: [
                    "--write-description",
                    "-o", "description:\(sidecarTemplate)",
                ])
            }
            if plan.settings.archival.saveInfoJSON {
                args.append(contentsOf: [
                    "--write-info-json",
                    "--clean-info-json",
                    "-o", "infojson:\(sidecarTemplate)",
                ])
            }
            if plan.settings.archival.saveThumbnail {
                args.append(contentsOf: [
                    "--write-thumbnail",
                    "--convert-thumbnails", "jpg",
                    "-o", "thumbnail:\(sidecarTemplate)",
                ])
            }
        }

        if plan.replaceExisting {
            args.append("--force-overwrites")
        } else if plan.isPlaylist, let archiveFile = plan.archiveIndexFile {
            args.append(contentsOf: ["--download-archive", archiveFile.path])
        }

        args.append(contentsOf: [
            "--retries", "5",
            "--fragment-retries", "5",
            "--retry-sleep", "2",
        ])

        if plan.settings.gentlePacingEnabled {
            args.append(contentsOf: [
                "--sleep-requests", "1.5",
                "--sleep-interval", "5",
                "--max-sleep-interval", "15",
            ])
            if plan.preset.mode == .video && plan.settings.subtitles.enabled {
                args.append(contentsOf: ["--sleep-subtitles", "2"])
            }
        } else if plan.isPlaylist {
            args.append(contentsOf: ["--sleep-requests", "1"])
        }

        args.append(contentsOf: plan.settings.auth.ytDlpArguments(appPaths: appPaths, targetURL: plan.url))

        args.append(contentsOf: [
            "--ignore-errors",
            "--no-quiet",
            "--newline",
            "--progress",
            "--progress-template",
            "download:\(progressPrefix)%(progress._percent_str)s\t%(progress._speed_str)s\t%(progress._eta_str)s\t%(info.playlist_index)s\t%(info.n_entries)s\t%(info.channel|NA)s\t%(info.uploader|NA)s\t%(info.title)s",
            "--print",
            "before_dl:\(itemStartPrefix)%(.{webpage_url,title,playlist_index,n_entries})j",
            "--print",
            "after_move:\(itemDonePrefix)%(.{webpage_url,filepath,title,playlist_index,n_entries})j",
        ])

        args.append("--")
        args.append(plan.url)
        return args
    }

    public static func relativeOutputTemplate(
        isPlaylist: Bool,
        preset: ArchivePreset? = nil,
        mp3AudioQuality: MP3AudioQuality = .bestVBR
    ) -> String {
        // Include quality suffix so different video resolutions and MP3 bitrates are clearly labeled and never collide.
        let qualitySuffix: String = {
            switch preset {
            case .video720p: return " [720p]"
            case .video1080p: return " [1080p]"
            case .audioMP3: return " [\(mp3AudioQuality.filenameTag)]"
            case .none: return ""
            }
        }()
        if isPlaylist {
            return "%(uploader,channel|Unknown)s/%(playlist_title|Playlist)s/%(playlist_index)02d - %(title)s\(qualitySuffix).%(ext)s"
        }
        return "%(uploader,channel|Unknown)s/%(title)s\(qualitySuffix).%(ext)s"
    }

    public static func outputTemplate(
        root: URL,
        isPlaylist: Bool,
        preset: ArchivePreset? = nil,
        mp3AudioQuality: MP3AudioQuality = .bestVBR
    ) -> String {
        "\(root.path)/\(relativeOutputTemplate(isPlaylist: isPlaylist, preset: preset, mp3AudioQuality: mp3AudioQuality))"
    }

    private static func videoArguments(maxHeight: Int, subtitles: SubtitleSettings) -> [String] {
        // Use yt-dlp format-sort 'res' (smallest dimension) so both landscape (1920x1080) and vertical Shorts (1080x1920) get full resolution.
        var args = [
            "-f", "bv*+ba/b",
            "-S", "res:\(maxHeight),vcodec:h264,ext:mp4:m4a",
            "--merge-output-format", "mp4",
            "--remux-video", "mp4",
            "--add-metadata",
            "--embed-thumbnail",
        ]

        if subtitles.enabled {
            args.append("--write-subs")
            if subtitles.includeAutoGenerated {
                args.append("--write-auto-subs")
            }
            args.append(contentsOf: [
                "--sub-langs=\(subtitles.languageSpec)",
                "--convert-subs", "srt",
            ])
            switch subtitles.outputMode {
            case .embedOnly:
                // Modern yt-dlp keeps external .srt files when --write-subs is paired with --embed-subs unless no-keep-subs is set.
                args.append(contentsOf: [
                    "--embed-subs",
                    "--compat-options", "no-keep-subs",
                ])
            case .embedAndKeepSRT:
                args.append("--embed-subs")
            case .standaloneSRTOnly:
                break
            }
        }

        return args
    }
}
