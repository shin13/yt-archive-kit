// Path: Tests/YTKCoreTests/YTKCoreTests.swift
// Brief: Verify domain invariants, yt-dlp command building, parsers, persistence, updater, coordinator, and POSIX cancellation.

import Foundation
import Testing
@testable import YTKCore

private actor FakeProcessRunner: ProcessRunnerProtocol {
    typealias Handler = @Sendable (ProcessRequest, (@Sendable (ProcessOutputLine) -> Void)?) async throws -> ProcessExecutionResult

    private let handler: Handler
    private(set) var recordedRequests: [ProcessRequest] = []

    init(handler: @escaping Handler) {
        self.handler = handler
    }

    func run(
        _ request: ProcessRequest,
        onLine: (@Sendable (ProcessOutputLine) -> Void)?
    ) async throws -> ProcessExecutionResult {
        recordedRequests.append(request)
        return try await handler(request, onLine)
    }

    func requests() -> [ProcessRequest] {
        recordedRequests
    }
}

private struct FakeHTTPDataLoader: HTTPDataLoader {
    let responses: [URL: Data]

    func data(from url: URL) async throws -> Data {
        guard let data = responses[url] else {
            throw YtDlpUpdateError.networkFailure("No stub for \(url)")
        }
        return data
    }
}

private func makeTempDir(_ name: String = UUID().uuidString) throws -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("ytk-tests-\(name)", isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

private func makeFakeExecutable(at url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data("#!/bin/sh\necho 2026.01.01\n".utf8).write(to: url)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
}

@Suite("Domain & URL Parsing")
struct DomainTests {
    @Test("VariantSelection supports multiple video qualities and never drops to zero outputs")
    func variantSelectionInvariant() throws {
        var selection = VariantSelection(includeAudio: false, videoQuality: .p1080)
        // Cannot deselect the sole remaining video quality
        selection.toggleVideoQuality(.p1080)
        #expect(selection.videoQualities == [.p1080])
        #expect(selection.selectedPresets == [.video1080p])

        // Can enable both 720p and 1080p simultaneously
        selection.toggleVideoQuality(.p720)
        #expect(selection.videoQualities == [.p720, .p1080])
        #expect(selection.selectedPresets == [.video720p, .video1080p])

        // Can also add MP3 alongside multiple video qualities
        selection.toggleAudio()
        #expect(selection.selectedPresets == [.video720p, .video1080p, .audioMP3])

        // Deselecting each video quality leaves MP3 active
        selection.toggleVideoQuality(.p720)
        #expect(selection.videoQualities == [.p1080])
        selection.toggleVideoQuality(.p1080)
        #expect(selection.videoQualities.isEmpty)
        #expect(selection.includeAudio == true)

        // Cannot turn off the last remaining audio output
        selection.toggleAudio()
        #expect(selection.includeAudio == true)

        // Backwards-compatible decoding from legacy v1.0.0 single videoQuality JSON
        let legacyJSON = Data(#"{"includeAudio":false,"videoQuality":"720p"}"#.utf8)
        let decodedLegacy = try JSONDecoder().decode(VariantSelection.self, from: legacyJSON)
        #expect(decodedLegacy.videoQualities == [.p720])
        #expect(decodedLegacy.includeAudio == false)

        // Round-trip multi-video selection
        let multi = VariantSelection(includeAudio: true, videoQualities: [.p720, .p1080])
        let encoded = try JSONEncoder().encode(multi)
        let decodedMulti = try JSONDecoder().decode(VariantSelection.self, from: encoded)
        #expect(decodedMulti == multi)
    }

    @Test("URLParser extracts deduplicated HTTP(S) lines in order")
    func urlParserExtraction() {
        let input = """
          https://www.youtube.com/watch?v=abc123
          not-a-url
          ftp://example.com/file
          https://www.youtube.com/watch?v=abc123
          http://youtu.be/xyz789
        """
        let urls = URLParser.extractURLs(from: input)
        #expect(urls == [
            "https://www.youtube.com/watch?v=abc123",
            "http://youtu.be/xyz789",
        ])

        // Reject credentials in URLs and leading-dash option injection
        #expect(URLParser.isValidHTTPURL("https://user:pass@youtube.com/watch?v=abc") == false)
        #expect(URLParser.isValidHTTPURL("--exec=whoami") == false)

        // Canonical identity deduplicates youtu.be, Shorts, and volatile tracking params
        let dupes = URLParser.extractURLs(from: """
        https://youtu.be/dQw4w9WgXcQ?si=track123&t=42
        https://m.youtube.com/watch?v=dQw4w9WgXcQ&feature=share
        https://www.youtube.com/shorts/dQw4w9WgXcQ?feature=share
        """)
        #expect(dupes.count == 1)
        #expect(URLParser.canonicalIdentity(for: "https://www.youtube.com/shorts/abc123XYZ") == "https://www.youtube.com/watch?v=abc123XYZ")
    }

    @Test("ParentStatusAggregator preserves skipped, succeeded, partial, and zero-success failure semantics")
    func parentAggregation() {
        let ok = ArchiveVariantResult(preset: .video1080p, status: .succeeded, outputPaths: ["/tmp/a.mp4"])
        let skip = ArchiveVariantResult(preset: .audioMP3, status: .skipped, outputPaths: ["/tmp/a.mp3"])
        let fail = ArchiveVariantResult(preset: .audioMP3, status: .failed, errorCode: "process_failed")
        let cancelled = ArchiveVariantResult(preset: .video720p, status: .cancelled, errorCode: "cancelled")

        #expect(ParentStatusAggregator.aggregate([skip]) == .skipped)
        #expect(ParentStatusAggregator.aggregate([ok, skip]) == .succeeded)
        #expect(ParentStatusAggregator.aggregate([ok, fail]) == .partial)
        #expect(ParentStatusAggregator.aggregate([fail]) == .failed)
        // Mixed failure + cancelled with 0 successes must NOT be reported as partial.
        #expect(ParentStatusAggregator.aggregate([fail, cancelled]) == .failed)
    }

    @Test("QueueGrouper groups items in UX priority order: Active -> Inspecting -> Attention -> Ready -> Completed")
    func queueGroupingPriorityOrder() {
        let items = [
            QueueItem(url: "https://youtu.be/done", status: .succeeded),
            QueueItem(url: "https://youtu.be/wait", status: .queued),
            QueueItem(url: "https://youtu.be/err", status: .failed),
            QueueItem(url: "https://youtu.be/skip", status: .skipped),
            QueueItem(url: "https://youtu.be/dl", status: .downloading),
            QueueItem(url: "https://youtu.be/insp", status: .inspecting),
            QueueItem(url: "https://youtu.be/partial", status: .partial),
        ]
        let groups = QueueGrouper.group(items)
        #expect(groups.map(\.kind) == [.active, .inspecting, .attention, .queued, .completed])
        #expect(groups[0].items.map(\.url) == ["https://youtu.be/dl"])
        #expect(groups[1].items.map(\.url) == ["https://youtu.be/insp"])
        #expect(groups[2].items.map(\.url) == ["https://youtu.be/err", "https://youtu.be/partial"])
        #expect(groups[3].items.map(\.url) == ["https://youtu.be/wait"])
        #expect(groups[4].items.map(\.url) == ["https://youtu.be/done", "https://youtu.be/skip"])
    }
}

@Suite("yt-dlp Command Builder & Parsers")
struct YtDlpEngineTests {
    @Test("Video 1080p builds QuickTime-compatible MP4, subtitles, and bundled ffmpeg location")
    func video1080pCommand() {
        let settings = AppSettings(
            subtitles: SubtitleSettings(enabled: true, languages: ["zh-TW", "en.*"], embed: true),
            auth: AuthSettings(mode: .file, cookieFilePath: "/tmp/cookies.txt")
        )
        let toolchain = ResolvedToolchain(
            ytDlp: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/yt-dlp"), source: .appBundle),
            ffmpeg: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/ffmpeg"), source: .appBundle),
            ffprobe: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/ffprobe"), source: .appBundle),
            quickJS: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/qjs"), source: .appBundle)
        )
        let plan = ArchiveExecutionPlan(
            url: "https://www.youtube.com/watch?v=test",
            preset: .video1080p,
            isPlaylist: false,
            outputRoot: URL(fileURLWithPath: "/tmp/Movies/100% Best"),
            settings: settings,
            toolchain: toolchain
        )
        let args = YtDlpCommandBuilder.buildArchiveArguments(plan: plan)

        #expect(args.contains("--ignore-config"))
        #expect(args.contains("--no-color"))
        #expect(args.contains("--ffmpeg-location"))
        #expect(args.contains("/app/bin"))
        #expect(args.contains("--js-runtimes"))
        #expect(args.contains("quickjs:/app/bin/qjs"))
        #expect(args.contains("-S"))
        #expect(args.contains("res:1080,vcodec:h264,ext:mp4:m4a"))
        #expect(args.contains("--merge-output-format"))
        #expect(args.contains("mp4"))
        #expect(args.contains("--embed-subs"))
        #expect(args.contains("--compat-options"))
        #expect(args.contains("no-keep-subs"))
        #expect(!args.contains("--write-auto-subs"))
        #expect(args.contains("--sub-langs=zh-TW,en.*"))
        #expect(args.contains("--embed-thumbnail"))
        #expect(args.contains("--cookies=/tmp/cookies.txt"))
        #expect(args.contains("-P"))
        #expect(args.contains("/tmp/Movies/100% Best"))
        #expect(args.contains("--trim-filenames"))
        #expect(args.contains("200"))
        // '--' must immediately precede the target URL to prevent option injection.
        let dashDashIndex = args.lastIndex(of: "--")
        #expect(dashDashIndex != nil)
        #expect(args[dashDashIndex! + 1] == "https://www.youtube.com/watch?v=test")
    }

    @Test("Subtitle settings support auto-generated fallback, 3 output modes, and legacy JSON decoding")
    func subtitleModesAndBackwardsCompatibility() throws {
        let toolchain = ResolvedToolchain(
            ytDlp: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/yt-dlp"), source: .appBundle),
            ffmpeg: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/ffmpeg"), source: .appBundle),
            ffprobe: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/ffprobe"), source: .appBundle),
            quickJS: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/qjs"), source: .appBundle)
        )

        // Legacy v1.0/v1.1 JSON with embed: true/false decodes seamlessly.
        let legacyEmbedTrue = try JSONDecoder().decode(
            SubtitleSettings.self,
            from: Data(#"{"enabled":true,"languages":["en.*"],"embed":true}"#.utf8)
        )
        #expect(legacyEmbedTrue.outputMode == .embedOnly)
        #expect(legacyEmbedTrue.includeAutoGenerated == false)

        let legacyEmbedFalse = try JSONDecoder().decode(
            SubtitleSettings.self,
            from: Data(#"{"enabled":true,"languages":["zh-TW"],"embed":false}"#.utf8)
        )
        #expect(legacyEmbedFalse.outputMode == .standaloneSRTOnly)
        #expect(legacyEmbedFalse.embed == false)

        // Embed + keep .srt + auto-generated fallback
        let keepSRTSettings = AppSettings(
            subtitles: SubtitleSettings(
                enabled: true,
                languages: ["zh-TW", "en.*"],
                outputMode: .embedAndKeepSRT,
                includeAutoGenerated: true
            )
        )
        let keepSRTArgs = YtDlpCommandBuilder.buildArchiveArguments(plan: ArchiveExecutionPlan(
            url: "https://www.youtube.com/watch?v=sub1",
            preset: .video1080p,
            isPlaylist: false,
            outputRoot: URL(fileURLWithPath: "/tmp/Movies"),
            settings: keepSRTSettings,
            toolchain: toolchain
        ))
        #expect(keepSRTArgs.contains("--write-subs"))
        #expect(keepSRTArgs.contains("--write-auto-subs"))
        #expect(keepSRTArgs.contains("--embed-subs"))
        #expect(!keepSRTArgs.contains("--compat-options"))
        #expect(!keepSRTArgs.contains("no-keep-subs"))

        // Standalone .srt only (no --embed-subs)
        let standaloneSettings = AppSettings(
            subtitles: SubtitleSettings(
                enabled: true,
                languages: ["en.*"],
                outputMode: .standaloneSRTOnly,
                includeAutoGenerated: false
            )
        )
        let standaloneArgs = YtDlpCommandBuilder.buildArchiveArguments(plan: ArchiveExecutionPlan(
            url: "https://www.youtube.com/watch?v=sub2",
            preset: .video720p,
            isPlaylist: false,
            outputRoot: URL(fileURLWithPath: "/tmp/Movies"),
            settings: standaloneSettings,
            toolchain: toolchain
        ))
        #expect(standaloneArgs.contains("--write-subs"))
        #expect(!standaloneArgs.contains("--write-auto-subs"))
        #expect(!standaloneArgs.contains("--embed-subs"))
        #expect(!standaloneArgs.contains("--compat-options"))

        // Round-trip persistence
        let encoded = try JSONEncoder().encode(keepSRTSettings.subtitles)
        let decoded = try JSONDecoder().decode(SubtitleSettings.self, from: encoded)
        #expect(decoded == keepSRTSettings.subtitles)
    }

    @Test("Archival extras attach clean flat sidecars for video only and deduplicate multi-video downloads")
    func archivalExtrasCommandAndCoordinatorDeduplication() async throws {
        let toolchain = ResolvedToolchain(
            ytDlp: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/yt-dlp"), source: .appBundle),
            ffmpeg: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/ffmpeg"), source: .appBundle),
            ffprobe: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/ffprobe"), source: .appBundle),
            quickJS: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/qjs"), source: .appBundle)
        )

        // Legacy settings JSON without archival key defaults cleanly to all disabled.
        let legacySettings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(legacySettings.archival == ArchivalSettings())
        #expect(legacySettings.archival.hasAnyEnabled == false)

        let archivalSettings = AppSettings(
            archival: ArchivalSettings(saveDescription: true, saveInfoJSON: true, saveThumbnail: true)
        )
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(archivalSettings))
        #expect(roundTripped.archival == archivalSettings.archival)

        // Video plan writes flat sidecars without quality tag and skips playlist metafiles.
        let videoArgs = YtDlpCommandBuilder.buildArchiveArguments(plan: ArchiveExecutionPlan(
            url: "https://www.youtube.com/watch?v=arch1",
            preset: .video1080p,
            isPlaylist: false,
            outputRoot: URL(fileURLWithPath: "/tmp/Movies"),
            settings: archivalSettings,
            toolchain: toolchain
        ))
        #expect(videoArgs.contains("--no-write-playlist-metafiles"))
        #expect(videoArgs.contains("--write-description"))
        #expect(videoArgs.contains("description:%(uploader,channel|Unknown)s/%(title)s.%(ext)s"))
        #expect(videoArgs.contains("--write-info-json"))
        #expect(videoArgs.contains("--clean-info-json"))
        #expect(videoArgs.contains("infojson:%(uploader,channel|Unknown)s/%(title)s.%(ext)s"))
        #expect(videoArgs.contains("--write-thumbnail"))
        #expect(videoArgs.contains("--convert-thumbnails"))
        #expect(videoArgs.contains("jpg"))
        #expect(videoArgs.contains("thumbnail:%(uploader,channel|Unknown)s/%(title)s.%(ext)s"))
        // Main video file remains on the flat path with quality suffix.
        #expect(videoArgs.contains("%(uploader,channel|Unknown)s/%(title)s [1080p].%(ext)s"))

        // Audio MP3 plan ignores video-only archival extras completely.
        let audioArgs = YtDlpCommandBuilder.buildArchiveArguments(plan: ArchiveExecutionPlan(
            url: "https://www.youtube.com/watch?v=arch1",
            preset: .audioMP3,
            isPlaylist: false,
            outputRoot: URL(fileURLWithPath: "/tmp/Music"),
            settings: archivalSettings,
            toolchain: toolchain
        ))
        #expect(!audioArgs.contains("--write-description"))
        #expect(!audioArgs.contains("--write-info-json"))
        #expect(!audioArgs.contains("--write-thumbnail"))
        #expect(!audioArgs.contains("--no-write-playlist-metafiles"))

        // Coordinator writes archival extras only once across 720p + 1080p sharing the same video output root.
        let tempDir = try makeTempDir("archival-dedup")
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let appPaths = AppPaths(appSupportDirectory: tempDir.appendingPathComponent("AppSupport", isDirectory: true))
        let fakeYtDlp = tempDir.appendingPathComponent("bin/yt-dlp")
        try makeFakeExecutable(at: fakeYtDlp)
        let videoDir = tempDir.appendingPathComponent("Movies", isDirectory: true)
        try FileManager.default.createDirectory(at: videoDir, withIntermediateDirectories: true)

        let runner = FakeProcessRunner { request, _ in
            let is720 = request.arguments.contains("res:720,vcodec:h264,ext:mp4:m4a")
            let fileURL = videoDir.appendingPathComponent(is720 ? "Demo [720p].mp4" : "Demo [1080p].mp4")
            try Data("video-bytes".utf8).write(to: fileURL)
            let payload = #"{"webpage_url":"https://www.youtube.com/watch?v=arch1","filepath":"\#(fileURL.path)","title":"Demo"}"#
            return ProcessExecutionResult(
                exitCode: 0,
                stdout: "YTK_ITEM_START\t\(payload)\nYTK_ITEM_DONE\t\(payload)\n",
                stderr: ""
            )
        }

        let coordinator = ArchiveCoordinator(
            appPaths: appPaths,
            binaryResolver: BinaryResolver(
                appPaths: appPaths,
                bundleResourceURL: nil,
                vendorBinDirectory: nil,
                allowSystemFallback: false
            ),
            processRunner: runner
        )
        let settings = AppSettings(
            videoOutputRoot: videoDir.path,
            archival: ArchivalSettings(saveDescription: true, saveInfoJSON: true, saveThumbnail: false),
            customYtDlpPath: fakeYtDlp.path
        )
        let item = QueueItem(
            url: "https://www.youtube.com/watch?v=arch1",
            selection: VariantSelection(includeAudio: false, videoQualities: [.p720, .p1080]),
            status: .queued
        )

        let outcome = await coordinator.archiveItem(item, settings: settings, replaceExisting: false) { _, _ in }
        #expect(outcome.status == .succeeded)
        let requests = await runner.requests()
        #expect(requests.count == 2)
        #expect(requests[0].arguments.contains("--write-description"))
        #expect(requests[0].arguments.contains("--write-info-json"))
        #expect(!requests[1].arguments.contains("--write-description"))
        #expect(!requests[1].arguments.contains("--write-info-json"))
    }

    @Test("AppUpdateChecker compares SemVer safely, validates release URLs, and ignores drafts/untrusted hosts")
    func appUpdateCheckerSemVerAndValidation() async throws {
        // SemVer precedence checks
        #expect(AppUpdateChecker.isNewer(latest: "v1.2.0", current: "1.1.0") == true)
        #expect(AppUpdateChecker.isNewer(latest: "1.10.0", current: "1.2.0") == true)
        #expect(AppUpdateChecker.isNewer(latest: "1.2.0", current: "1.2.0-beta.1") == true)
        #expect(AppUpdateChecker.isNewer(latest: "1.2.0-beta.1", current: "1.2.0") == false)
        #expect(AppUpdateChecker.isNewer(latest: "1.2.0", current: "1.2.0") == false)
        #expect(AppUpdateChecker.isNewer(latest: "1.2.0", current: "dev") == false)

        // Trusted GitHub release payload succeeds
        let validPayload = Data(#"""
        {
          "tag_name": "v1.2.0",
          "html_url": "https://github.com/shin13/yt-archive-kit/releases/tag/v1.2.0",
          "draft": false,
          "prerelease": false
        }
        """#.utf8)
        let loader = FakeHTTPDataLoader(responses: [AppUpdateChecker.latestReleaseAPI: validPayload])
        let checker = AppUpdateChecker(httpLoader: loader)
        let result = try await checker.checkForUpdate(currentVersion: "1.1.0")
        #expect(result.updateAvailable == true)
        #expect(result.latestVersion == "1.2.0")
        #expect(result.release.releasePageURL.absoluteString == "https://github.com/shin13/yt-archive-kit/releases/tag/v1.2.0")

        let upToDate = try await checker.checkForUpdate(currentVersion: "1.2.0")
        #expect(upToDate.updateAvailable == false)

        // Untrusted release URL must be rejected
        let untrustedPayload = Data(#"""
        {
          "tag_name": "v9.9.9",
          "html_url": "https://evil.example.com/shin13/yt-archive-kit/releases/tag/v9.9.9",
          "draft": false,
          "prerelease": false
        }
        """#.utf8)
        #expect(throws: AppUpdateError.untrustedReleaseURL) {
            _ = try AppUpdateChecker.parseReleaseJSON(untrustedPayload)
        }

        // Legacy settings JSON without checkAppUpdatesOnLaunch defaults cleanly to false
        let legacySettings = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(legacySettings.checkAppUpdatesOnLaunch == false)
    }

    @Test("Audio MP3 command respects configured MP3 audio quality and defaults to best VBR")
    func audioMP3QualityCommandAndPersistence() throws {
        let toolchain = ResolvedToolchain(
            ytDlp: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/yt-dlp"), source: .appBundle),
            ffmpeg: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/ffmpeg"), source: .appBundle),
            ffprobe: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/ffprobe"), source: .appBundle),
            quickJS: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/qjs"), source: .appBundle)
        )

        // Legacy settings JSON without mp3AudioQuality defaults cleanly to .bestVBR ("0").
        let legacyDecoded = try JSONDecoder().decode(AppSettings.self, from: Data("{}".utf8))
        #expect(legacyDecoded.mp3AudioQuality == .bestVBR)

        let customSettings = AppSettings(mp3AudioQuality: .kbps192)
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: try JSONEncoder().encode(customSettings))
        #expect(roundTripped.mp3AudioQuality == .kbps192)

        let plan = ArchiveExecutionPlan(
            url: "https://www.youtube.com/watch?v=audio",
            preset: .audioMP3,
            isPlaylist: false,
            outputRoot: URL(fileURLWithPath: "/tmp/Music/YTK"),
            settings: customSettings,
            toolchain: toolchain
        )
        let args = YtDlpCommandBuilder.buildArchiveArguments(plan: plan)
        let qualityIndex = args.firstIndex(of: "--audio-quality")
        #expect(qualityIndex != nil)
        #expect(args[qualityIndex! + 1] == "192K")
        let outputIndex = args.firstIndex(of: "-o")
        #expect(outputIndex != nil)
        #expect(args[outputIndex! + 1] == "%(uploader,channel|Unknown)s/%(title)s [192k].%(ext)s")
    }

    @Test("Opt-in browser cookies generate expected yt-dlp arguments and default to none")
    func optInBrowserCookieArguments() throws {
        let defaultAuth = AuthSettings()
        #expect(defaultAuth.mode == .none)
        #expect(defaultAuth.ytDlpArguments().isEmpty)

        let chromeAuth = AuthSettings(mode: .browser, browser: .chrome)
        #expect(chromeAuth.ytDlpArguments() == ["--cookies-from-browser", "chrome"])

        let profiledAuth = AuthSettings(mode: .browser, browser: .firefox, browserProfile: "Personal")
        #expect(profiledAuth.ytDlpArguments() == ["--cookies-from-browser", "firefox:Personal"])
        // Browser and file cookies are strictly scoped to HTTPS YouTube hosts when targetURL is provided.
        #expect(profiledAuth.ytDlpArguments(targetURL: "https://www.youtube.com/watch?v=abc") == ["--cookies-from-browser", "firefox:Personal"])
        #expect(profiledAuth.ytDlpArguments(targetURL: "http://www.youtube.com/watch?v=abc").isEmpty)
        #expect(profiledAuth.ytDlpArguments(targetURL: "https://example.com/playlist").isEmpty)
        let fileAuth = AuthSettings(mode: .file, cookieFilePath: "/tmp/cookies.txt")
        #expect(fileAuth.ytDlpArguments(targetURL: "https://youtu.be/abc") == ["--cookies=/tmp/cookies.txt"])
        #expect(fileAuth.ytDlpArguments(targetURL: "https://example.com/feed").isEmpty)

        let inspectArgs = YtDlpCommandBuilder.buildInspectArguments(
            url: "https://youtu.be/abc",
            auth: profiledAuth,
            toolchain: ResolvedToolchain(
                ytDlp: nil,
                ffmpeg: nil,
                ffprobe: nil,
                quickJS: ResolvedBinary(url: URL(fileURLWithPath: "/app/bin/qjs"), source: .appBundle)
            )
        )
        #expect(inspectArgs.contains("--cookies-from-browser"))
        #expect(inspectArgs.contains("firefox:Personal"))
        #expect(inspectArgs.contains("--js-runtimes"))
        #expect(inspectArgs.contains("quickjs:/app/bin/qjs"))

        // Legacy settings.json with cookieFilePath migrates cleanly into AuthSettings(.file) and defaults language to zh-Hant.
        let legacyJSON = Data(#"{"cookieFilePath":"/tmp/old-cookies.txt"}"#.utf8)
        let decoded = try JSONDecoder().decode(AppSettings.self, from: legacyJSON)
        #expect(decoded.auth.mode == .file)
        #expect(decoded.auth.cookieFilePath == "/tmp/old-cookies.txt")
        #expect(decoded.language == .zhHant)

        // Language round-trip serialization
        let englishSettings = AppSettings(language: .en, appearance: .dark, gentlePacingEnabled: true)
        let encoded = try JSONEncoder().encode(englishSettings)
        let roundTripped = try JSONDecoder().decode(AppSettings.self, from: encoded)
        #expect(roundTripped.language == .en)
        #expect(roundTripped.appearance == .dark)
        #expect(roundTripped.gentlePacingEnabled == true)
        #expect(roundTripped.effectiveMaxConcurrentDownloads == 1)

        // Gentle pacing emits randomized sleep and subtitle sleep flags
        let pacedPlan = ArchiveExecutionPlan(
            url: "https://youtu.be/paced",
            preset: .video720p,
            isPlaylist: false,
            outputRoot: URL(fileURLWithPath: "/tmp/Movies/YTK"),
            settings: AppSettings(
                subtitles: SubtitleSettings(enabled: true),
                gentlePacingEnabled: true
            ),
            toolchain: ResolvedToolchain(ytDlp: nil, ffmpeg: nil, ffprobe: nil)
        )
        let pacedArgs = YtDlpCommandBuilder.buildArchiveArguments(plan: pacedPlan)
        #expect(pacedArgs.contains("--sleep-requests"))
        #expect(pacedArgs.contains("1.5"))
        #expect(pacedArgs.contains("--sleep-interval"))
        #expect(pacedArgs.contains("5"))
        #expect(pacedArgs.contains("--max-sleep-interval"))
        #expect(pacedArgs.contains("15"))
        #expect(pacedArgs.contains("--sleep-subtitles"))
        #expect(pacedArgs.contains("2"))

        // Missing browser cookies database classifies as authentication_required.
        let diag = YtDlpDiagnosticClassifier.classifyFailure(
            stderr: #"ERROR: could not find chrome cookies database in "/Users/test/Library/Application Support/Google/Chrome""#,
            stdout: "",
            exitCode: 1
        )
        #expect(diag.errorCode == "authentication_required")
        #expect(YtDlpDiagnosticClassifier.authGuidanceKind(for: diag.message) == .browserCookieAccess)
    }

    @Test("YtDlpDiagnosticClassifier recognizes all auth variants and maps distinct recovery guidance")
    func authDiagnosticClassificationAndGuidance() {
        let cases: [(String, AuthFailureGuidanceKind)] = [
            ("ERROR: [youtube] abc: Sign in to confirm you're not a bot.", .signInRequired),
            ("ERROR: [youtube] abc: Login required to view this video.", .signInRequired),
            ("ERROR: [youtube] abc: The provided YouTube account cookies are no longer valid.", .sessionExpired),
            ("ERROR: [youtube] abc: Join this channel to get access to members-only content.", .privateOrMembersOnly),
            ("ERROR: [youtube] abc: Private video. Sign in if you've been granted access.", .privateOrMembersOnly),
            ("ERROR: Failed to decrypt with DPAPI / keychain (database is locked)", .browserCookieAccess),
        ]

        for (stderr, expectedKind) in cases {
            let diag = YtDlpDiagnosticClassifier.classifyFailure(stderr: stderr, stdout: "", exitCode: 1)
            #expect(diag.errorCode == "authentication_required", "Expected auth error for: \(stderr)")
            #expect(YtDlpDiagnosticClassifier.authGuidanceKind(for: diag.message) == expectedKind)
        }
    }

    @Test("NetscapeCookieFormatter filters domains, requires auth cookie, and saves with 0600 permissions")
    func netscapeSessionCookieFormatting() throws {
        let root = try makeTempDir("session-cookies")
        defer { try? FileManager.default.removeItem(at: root) }
        let appPaths = AppPaths(appSupportDirectory: root)

        let unauthCookies = [
            PortableCookie(domain: ".youtube.com", path: "/", isSecure: true, expiresDate: nil, name: "PREF", value: "tz=Asia.Taipei"),
            PortableCookie(domain: ".example.com", path: "/", isSecure: true, expiresDate: nil, name: "SID", value: "unrelated"),
        ]
        #expect(throws: SessionCookieError.notSignedIn) {
            try NetscapeCookieFormatter.saveSession(cookies: unauthCookies, to: appPaths.sessionCookiesFile)
        }

        let authCookies = unauthCookies + [
            PortableCookie(domain: ".youtube.com", path: "/", isSecure: true, expiresDate: Date(timeIntervalSince1970: 1_900_000_000), name: "SAPISID", value: "token123"),
        ]
        try NetscapeCookieFormatter.saveSession(cookies: authCookies, to: appPaths.sessionCookiesFile)

        let savedText = try String(contentsOf: appPaths.sessionCookiesFile, encoding: .utf8)
        #expect(savedText.contains("# Netscape HTTP Cookie File"))
        #expect(savedText.contains(".youtube.com\tTRUE\t/\tTRUE\t1900000000\tSAPISID\ttoken123"))
        #expect(!savedText.contains("example.com"))

        let attrs = try FileManager.default.attributesOfItem(atPath: appPaths.sessionCookiesFile.path)
        let perms = (attrs[.posixPermissions] as? NSNumber)?.intValue
        #expect(perms == 0o600)

        let sessionAuth = AuthSettings(mode: .appSession)
        #expect(
            sessionAuth.ytDlpArguments(appPaths: appPaths, targetURL: "https://www.youtube.com/watch?v=abc")
                == ["--cookies=\(appPaths.sessionCookiesFile.path)"]
        )
        // Session cookies must not leak over cleartext HTTP or to unrelated domains.
        #expect(sessionAuth.ytDlpArguments(appPaths: appPaths, targetURL: "http://www.youtube.com/watch?v=abc").isEmpty)
        #expect(sessionAuth.ytDlpArguments(appPaths: appPaths, targetURL: "https://example.com/video").isEmpty)

        // Reject tab/newline cookie injection and expired cookies
        let trickyCookies = [
            PortableCookie(domain: ".youtube.com", path: "/", isSecure: true, expiresDate: Date(timeIntervalSince1970: 100), name: "SID", value: "expired"),
            PortableCookie(domain: ".youtube.com", path: "/", isSecure: true, expiresDate: nil, name: "BAD\tNAME", value: "x\ny"),
        ]
        #expect(NetscapeCookieFormatter.hasAuthenticatedYouTubeSession(in: trickyCookies) == false)
    }

    @Test("Item event parser decodes JSON events safely even when titles contain tabs or newlines")
    func jsonItemEventParsingWithSpecialChars() {
        let stdout = """
        YTK_ITEM_START\t{"webpage_url":"https://youtu.be/one","title":"Track\\tOne\\nLine2","playlist_index":1,"n_entries":2}
        YTK_ITEM_DONE\t{"webpage_url":"https://www.youtube.com/watch?v=one&si=abc","filepath":"/tmp/Track One.mp3","title":"Track\\tOne\\nLine2","playlist_index":1,"n_entries":2}
        YTK_ITEM_START\t{"webpage_url":"https://youtu.be/two","title":"Track Two","playlist_index":2,"n_entries":2}
        """
        let parsed = YtDlpItemEventParser.parse(stdout: stdout)
        #expect(parsed.completed.count == 1)
        #expect(parsed.completed[0].filepath == "/tmp/Track One.mp3")
        #expect(parsed.missingCompletions.count == 1)
        #expect(parsed.missingCompletions[0].playlistIndex == 2)
    }

    @Test("ArchiveCoordinator.testAuthentication validates missing cookie file and live probe")
    func testAuthenticationFlow() async throws {
        let root = try makeTempDir("auth-test")
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let bundleRes = root.appendingPathComponent("BundleRes")
        try makeFakeExecutable(at: bundleRes.appendingPathComponent("bin/yt-dlp"))

        let fakeRunner = FakeProcessRunner { _, _ in
            ProcessExecutionResult(
                exitCode: 0,
                stdout: #"{"title":"Me at the zoo","channel":"jawed","webpage_url":"https://www.youtube.com/watch?v=jNQXAC9IVRw"}"#,
                stderr: ""
            )
        }
        let resolver = BinaryResolver(
            appPaths: appPaths,
            bundleResourceURL: bundleRes,
            vendorBinDirectory: root.appendingPathComponent("none"),
            allowSystemFallback: false
        )
        let coordinator = ArchiveCoordinator(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: fakeRunner
        )

        // Missing cookie file fails fast without launching yt-dlp
        let missingFileSettings = AppSettings(
            auth: AuthSettings(mode: .file, cookieFilePath: root.appendingPathComponent("does-not-exist.txt").path)
        )
        let missingResult = await coordinator.testAuthentication(settings: missingFileSettings)
        #expect(missingResult.ok == false)
        #expect(missingResult.errorCode == "credentials_missing")
        #expect(await fakeRunner.requests().isEmpty)

        // Browser mode probes YouTube metadata without downloading
        let browserSettings = AppSettings(auth: AuthSettings(mode: .browser, browser: .firefox))
        let okResult = await coordinator.testAuthentication(settings: browserSettings)
        #expect(okResult.ok == true)
        #expect(okResult.message.contains("Me at the zoo"))
        let recorded = await fakeRunner.requests()
        #expect(recorded.count == 1)
        #expect(recorded[0].arguments.contains("--cookies-from-browser"))
        #expect(recorded[0].arguments.contains("firefox"))
    }

    @Test("Output templates include playlist folder, zero-padded index, and video/audio quality suffixes")
    func playlistTemplate() {
        let audioVBRTemplate = YtDlpCommandBuilder.outputTemplate(
            root: URL(fileURLWithPath: "/tmp/Music/YTK"),
            isPlaylist: true,
            preset: .audioMP3
        )
        #expect(audioVBRTemplate == "/tmp/Music/YTK/%(uploader,channel|Unknown)s/%(playlist_title|Playlist)s/%(playlist_index)02d - %(title)s [VBR].%(ext)s")

        let audio192Template = YtDlpCommandBuilder.outputTemplate(
            root: URL(fileURLWithPath: "/tmp/Music/YTK"),
            isPlaylist: false,
            preset: .audioMP3,
            mp3AudioQuality: .kbps192
        )
        #expect(audio192Template == "/tmp/Music/YTK/%(uploader,channel|Unknown)s/%(title)s [192k].%(ext)s")

        let video720Template = YtDlpCommandBuilder.outputTemplate(
            root: URL(fileURLWithPath: "/tmp/Movies/YTK"),
            isPlaylist: false,
            preset: .video720p
        )
        let video1080Template = YtDlpCommandBuilder.outputTemplate(
            root: URL(fileURLWithPath: "/tmp/Movies/YTK"),
            isPlaylist: false,
            preset: .video1080p
        )
        #expect(video720Template == "/tmp/Movies/YTK/%(uploader,channel|Unknown)s/%(title)s [720p].%(ext)s")
        #expect(video1080Template == "/tmp/Movies/YTK/%(uploader,channel|Unknown)s/%(title)s [1080p].%(ext)s")
        #expect(video720Template != video1080Template)
    }

    @Test("Progress parser extracts fraction, speed, ETA, channel, author, and playlist index")
    func progressParsing() {
        let line = "YTK_PROGRESS\t 42.5%\t 3.2MiB/s\t00:18\t3\t12\tMusic Channel\tArtist Name\tDemo Track"
        let progress = YtDlpProgressParser.parse(line: line, activePreset: .audioMP3)
        #expect(progress != nil)
        #expect(progress?.fractionCompleted == 0.425)
        #expect(progress?.speedText == "3.2MiB/s")
        #expect(progress?.etaText == "00:18")
        #expect(progress?.playlistIndex == 3)
        #expect(progress?.playlistCount == 12)
        #expect(progress?.currentChannel == "Music Channel")
        #expect(progress?.currentAuthor == "Artist Name")
        #expect(progress?.currentItemTitle == "Demo Track")
    }

    @Test("Item event parser detects partial playlist failures")
    func partialPlaylistDetection() {
        let stdout = """
        YTK_ITEM_START\thttps://youtu.be/one\tTrack One\t1\t2
        YTK_ITEM_DONE\thttps://youtu.be/one\t/tmp/one.mp3\tTrack One\t1\t2
        YTK_ITEM_START\thttps://youtu.be/two\tTrack Two\t2\t2
        """
        let parsed = YtDlpItemEventParser.parse(stdout: stdout)
        #expect(parsed.completed.count == 1)
        #expect(parsed.missingCompletions.count == 1)
        #expect(parsed.missingCompletions.first?.title == "Track Two")
        #expect(parsed.missingCompletions.first?.playlistIndex == 2)
    }

    @Test("Metadata decoder handles playlist JSON cleanly")
    func playlistMetadataDecode() throws {
        let json = """
        WARNING: ignored preamble
        {"_type":"playlist","title":"My Mix","channel":"Cool Channel","creator":"Lead Creator","playlist_count":4,"webpage_url":"https://youtube.com/playlist?list=123","entries":[{"id":"a"},{"id":"b"}]}
        """
        let metadata = try YtDlpMetadataInspector.decodeMetadata(
            from: json,
            fallbackURL: "https://youtube.com/playlist?list=123"
        )
        #expect(metadata.isPlaylist == true)
        #expect(metadata.playlistTitle == "My Mix")
        #expect(metadata.playlistItemCount == 4)
        #expect(metadata.channel == "Cool Channel")
        #expect(metadata.author == "Lead Creator")
    }
}

@Suite("Binary Resolution, Persistence & Self-Updater")
struct RuntimeAndPersistenceTests {
    @Test("BinaryResolver prefers managed Application Support update over bundled yt-dlp")
    func binaryResolverPriority() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let bundleRes = root.appendingPathComponent("BundleResources")

        let bundledYtDlp = bundleRes.appendingPathComponent("bin/yt-dlp")
        try makeFakeExecutable(at: bundledYtDlp)

        let resolver = BinaryResolver(
            appPaths: appPaths,
            bundleResourceURL: bundleRes,
            vendorBinDirectory: root.appendingPathComponent("empty-vendor"),
            allowSystemFallback: false
        )

        #expect(resolver.resolveYtDlp()?.source == .appBundle)

        try makeFakeExecutable(at: appPaths.managedYtDlpBinary)
        #expect(resolver.resolveYtDlp()?.source == .managedUpdate)
    }

    @Test("PresenceChecker requires both succeeded history record AND non-empty file on disk")
    func presenceChecksPhysicalFile() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let history = HistoryStore(fileURL: root.appendingPathComponent("history.jsonl"))
        let outputFile = root.appendingPathComponent("video.mp4")
        try Data("video-bytes".utf8).write(to: outputFile)

        try history.append([
            HistoryRecord(
                itemID: UUID(),
                url: "https://youtu.be/abc",
                title: "Test",
                channel: "Chan",
                mode: .video,
                preset: .video1080p,
                status: .succeeded,
                outputPaths: [outputFile.path]
            ),
        ])

        let checker = PresenceChecker(historyStore: history)
        // Canonical YouTube URL match + preset scoping (1080p archived does NOT falsely skip 720p or MP3).
        #expect(checker.check(url: "https://www.youtube.com/watch?v=abc&t=30s", preset: .video1080p).isArchivedOnDisk == true)
        #expect(checker.check(url: "https://youtu.be/abc", preset: .video720p).isArchivedOnDisk == false)
        #expect(checker.check(url: "https://youtu.be/abc", preset: .audioMP3).isArchivedOnDisk == false)

        // Symlink pointing to an empty file must NOT pass OutputFileValidator.
        let emptyFile = root.appendingPathComponent("empty.mp4")
        try Data().write(to: emptyFile)
        let symlink = root.appendingPathComponent("link.mp4")
        try FileManager.default.createSymbolicLink(at: symlink, withDestinationURL: emptyFile)
        #expect(OutputFileValidator.existingNonEmptyFiles(from: [symlink.path]).isEmpty)

        // Deleting file on disk allows re-downloading without being stuck skipped.
        try FileManager.default.removeItem(at: outputFile)
        #expect(checker.check(url: "https://youtu.be/abc", preset: .video1080p).isArchivedOnDisk == false)
    }

    @Test("QueueStore recovers in-flight downloads as cancelled on reload")
    func queueRecovery() throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let store = QueueStore(fileURL: root.appendingPathComponent("queue.json"))
        let item = QueueItem(url: "https://youtu.be/live", status: .downloading)
        try store.save([item])

        let reloaded = store.load()
        #expect(reloaded.count == 1)
        #expect(reloaded[0].status == .cancelled)
        #expect(reloaded[0].errorCode == "interrupted")
    }

    @Test("YtDlpUpdater verifies SHA-256 checksum and rejects tampered binaries")
    func updaterChecksumVerification() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let binaryURL = URL(string: "https://example.com/yt-dlp_macos")!
        let checksumURL = URL(string: "https://example.com/SHA2-256SUMS")!
        let payload = Data("#!/bin/sh\necho 2026.05.01\n".utf8)
        let validHash = YtDlpUpdater.sha256Hex(of: payload)
        let checksumText = Data("\(validHash)  yt-dlp_macos\n".utf8)

        let release = YtDlpReleaseInfo(
            tagName: "2026.05.01",
            binaryDownloadURL: binaryURL,
            checksumsDownloadURL: checksumURL
        )

        let fakeRunner = FakeProcessRunner { _, _ in
            ProcessExecutionResult(exitCode: 0, stdout: "2026.05.01\n", stderr: "")
        }

        // Valid checksum installs atomically
        let updater = YtDlpUpdater(
            appPaths: appPaths,
            processRunner: fakeRunner,
            httpLoader: FakeHTTPDataLoader(responses: [binaryURL: payload, checksumURL: checksumText])
        )
        let installedVersion = try await updater.installUpdate(from: release)
        #expect(installedVersion == "2026.05.01")
        #expect(FileManager.default.isExecutableFile(atPath: appPaths.managedYtDlpBinary.path))

        // Tampered payload fails SHA-256 verification
        let badUpdater = YtDlpUpdater(
            appPaths: appPaths,
            processRunner: fakeRunner,
            httpLoader: FakeHTTPDataLoader(responses: [binaryURL: Data("tampered".utf8), checksumURL: checksumText])
        )
        await #expect(throws: YtDlpUpdateError.self) {
            _ = try await badUpdater.installUpdate(from: release)
        }

        // Binary-mode '*' checksum prefix parses cleanly and untrusted release hosts are rejected.
        #expect(YtDlpUpdater.extractSHA256(forAsset: "yt-dlp_macos", from: "\(validHash) *yt-dlp_macos\n") == validHash)
        let badHostJSON = Data(#"{"tag_name":"2026.06.01","assets":[{"name":"yt-dlp_macos","browser_download_url":"https://evil.example/yt-dlp_macos"},{"name":"SHA2-256SUMS","browser_download_url":"https://evil.example/SHA2-256SUMS"}]}"#.utf8)
        #expect(throws: YtDlpUpdateError.self) {
            _ = try YtDlpUpdater.parseReleaseJSON(badHostJSON)
        }
    }
}

@Suite("Coordinator & Real POSIX Subprocess Lifecycle")
struct CoordinatorAndProcessTests {
    @Test("ArchiveCoordinator executes multi-variant audio+video and persists canonical history")
    func multiVariantArchiveFlow() async throws {
        let root = try makeTempDir()
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let bundleRes = root.appendingPathComponent("BundleRes")
        try makeFakeExecutable(at: bundleRes.appendingPathComponent("bin/yt-dlp"))
        try makeFakeExecutable(at: bundleRes.appendingPathComponent("bin/ffmpeg"))

        let videoOut = root.appendingPathComponent("Movies/Chan/Demo.mp4")
        let audioOut = root.appendingPathComponent("Music/Chan/Demo.mp3")

        let fakeRunner = FakeProcessRunner { request, onLine in
            let isAudio = request.arguments.contains("--extract-audio")
            let target = isAudio ? audioOut : videoOut
            try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("media-content".utf8).write(to: target)

            onLine?(ProcessOutputLine(stream: .stdout, text: "YTK_PROGRESS\t 50.0%\t 2.0MiB/s\t00:05\tNA\tNA\tDemo"))

            let stdout = """
            YTK_ITEM_START\thttps://youtu.be/demo\tDemo\tNA\tNA
            YTK_ITEM_DONE\thttps://youtu.be/demo\t\(target.path)\tDemo\tNA\tNA
            """
            return ProcessExecutionResult(exitCode: 0, stdout: stdout, stderr: "")
        }

        let resolver = BinaryResolver(
            appPaths: appPaths,
            bundleResourceURL: bundleRes,
            vendorBinDirectory: root.appendingPathComponent("none"),
            allowSystemFallback: false
        )
        let historyStore = HistoryStore(fileURL: appPaths.historyFile)
        let coordinator = ArchiveCoordinator(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: fakeRunner,
            historyStore: historyStore
        )

        let settings = AppSettings(
            videoOutputRoot: root.appendingPathComponent("Movies").path,
            audioOutputRoot: root.appendingPathComponent("Music").path
        )
        let item = QueueItem(
            url: "https://youtu.be/demo",
            metadata: MediaMetadata(title: "Demo", channel: "Chan", webpageURL: "https://youtu.be/demo"),
            selection: VariantSelection(includeAudio: true, videoQuality: .p1080)
        )

        let outcome = await coordinator.archiveItem(item, settings: settings, replaceExisting: false) { _, _ in }
        #expect(outcome.status == .succeeded)
        #expect(outcome.variantResults.count == 2)

        let records = try historyStore.readAll()
        #expect(records.count == 2)

        // Running again without replace skips both variants via PresenceChecker
        let secondOutcome = await coordinator.archiveItem(item, settings: settings, replaceExisting: false) { _, _ in }
        #expect(secondOutcome.status == .skipped)
    }

    @Test("POSIXProcessRunner terminates spawned process group cleanly on Task cancellation")
    func posixCancellationTerminatesChildGroup() async throws {
        let runner = POSIXProcessRunner()
        let root = try makeTempDir("cancel")
        defer { try? FileManager.default.removeItem(at: root) }

        let pidFile = root.appendingPathComponent("child.pid")
        // Spawn a shell that forks a grandchild sleep and writes the grandchild PID to disk.
        let script = "sleep 30 & echo $! > '\(pidFile.path)'; wait"
        let request = ProcessRequest(
            executableURL: URL(fileURLWithPath: "/bin/sh"),
            arguments: ["-c", script]
        )

        let task = Task {
            try await runner.run(request)
        }

        // Wait briefly for child.pid to appear
        for _ in 0..<40 {
            if FileManager.default.fileExists(atPath: pidFile.path) { break }
            try await Task.sleep(for: .milliseconds(50))
        }

        task.cancel()
        let result = try await task.value
        #expect(result.wasCancelled == true)

        if let pidText = try? String(contentsOf: pidFile, encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines),
           let childPid = pid_t(pidText)
        {
            // Give OS a moment to reap the SIGTERM'd grandchild in the same process group.
            try await Task.sleep(for: .milliseconds(200))
            let alive = Darwin.kill(childPid, 0) == 0
            #expect(alive == false, "Grandchild process \(childPid) survived process-group cancellation")
        }
    }

    @Test("POSIXProcessRunner preserves multi-byte CJK UTF-8 output across 8KB chunk boundaries")
    func posixUtf8MultiByteBoundary() async throws {
        let runner = POSIXProcessRunner()
        // Emit >16KB of 3-byte Traditional Chinese characters so UTF-8 codepoints straddle read() boundaries.
        let chunk = String(repeating: "繁體中文測試標題影音歸檔", count: 500)
        let request = ProcessRequest(
            executableURL: URL(fileURLWithPath: "/usr/bin/printf"),
            arguments: ["%s", chunk]
        )
        let result = try await runner.run(request)
        #expect(result.exitCode == 0)
        #expect(result.stdout == chunk)
    }

    @Test("ArchiveCoordinator cancels queued waiter immediately without hanging behind active download")
    func waitingSlotCancelsImmediately() async throws {
        let root = try makeTempDir("waiter-cancel")
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let bundleRes = root.appendingPathComponent("BundleRes")
        try makeFakeExecutable(at: bundleRes.appendingPathComponent("bin/yt-dlp"))

        let fakeRunner = FakeProcessRunner { _, _ in
            try? await Task.sleep(for: .seconds(5))
            return ProcessExecutionResult(exitCode: 0, stdout: "", stderr: "", wasCancelled: true)
        }
        let resolver = BinaryResolver(
            appPaths: appPaths,
            bundleResourceURL: bundleRes,
            vendorBinDirectory: root.appendingPathComponent("none"),
            allowSystemFallback: false
        )
        let coordinator = ArchiveCoordinator(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: fakeRunner
        )
        let settings = AppSettings(
            videoOutputRoot: root.appendingPathComponent("Movies").path,
            audioOutputRoot: root.appendingPathComponent("Music").path,
            maxConcurrentDownloads: 1
        )

        let item1 = QueueItem(url: "https://youtu.be/first")
        let item2 = QueueItem(url: "https://youtu.be/second")

        let task1 = Task {
            await coordinator.archiveItem(item1, settings: settings, replaceExisting: false) { _, _ in }
        }
        // Let item1 acquire the single slot.
        try await Task.sleep(for: .milliseconds(50))

        let start = Date()
        let task2 = Task {
            await coordinator.archiveItem(item2, settings: settings, replaceExisting: false) { _, _ in }
        }
        try await Task.sleep(for: .milliseconds(50))
        await coordinator.cancelItem(item2.id)
        let outcome2 = await task2.value
        let elapsed = Date().timeIntervalSince(start)

        task1.cancel()
        await coordinator.cancelItem(item1.id)
        _ = await task1.value

        #expect(outcome2.status == .cancelled)
        #expect(elapsed < 1.0, "Cancelled waiter took \(elapsed)s instead of returning immediately")
    }

    @Test("ArchiveCoordinator preserves authentication_required when a playlist partially fails on auth")
    func partialPlaylistPreservesAuthErrorCode() async throws {
        let root = try makeTempDir("partial-playlist-auth")
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let bundleRes = root.appendingPathComponent("BundleRes")
        try makeFakeExecutable(at: bundleRes.appendingPathComponent("bin/yt-dlp"))

        let audioDir = root.appendingPathComponent("Music")
        try FileManager.default.createDirectory(at: audioDir, withIntermediateDirectories: true)
        let firstOutput = audioDir.appendingPathComponent("Track 1.mp3")
        try Data("audio-bytes".utf8).write(to: firstOutput)

        let fakeRunner = FakeProcessRunner { _, _ in
            let stdout = """
            YTK_ITEM_START\t{"webpage_url":"https://youtu.be/ok1","title":"Track 1","playlist_index":1,"n_entries":2}
            YTK_ITEM_DONE\t{"webpage_url":"https://youtu.be/ok1","filepath":"\(firstOutput.path)","title":"Track 1","playlist_index":1,"n_entries":2}
            YTK_ITEM_START\t{"webpage_url":"https://youtu.be/bot2","title":"Track 2","playlist_index":2,"n_entries":2}
            """
            let stderr = "ERROR: [youtube] bot2: Sign in to confirm you're not a bot."
            return ProcessExecutionResult(exitCode: 1, stdout: stdout, stderr: stderr)
        }
        let resolver = BinaryResolver(
            appPaths: appPaths,
            bundleResourceURL: bundleRes,
            vendorBinDirectory: root.appendingPathComponent("none"),
            allowSystemFallback: false
        )
        let coordinator = ArchiveCoordinator(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: fakeRunner
        )
        let settings = AppSettings(
            videoOutputRoot: root.appendingPathComponent("Movies").path,
            audioOutputRoot: audioDir.path
        )
        let item = QueueItem(
            url: "https://www.youtube.com/playlist?list=PL123",
            metadata: MediaMetadata(
                title: "Mixed Playlist",
                channel: "Test Channel",
                playlistTitle: "Mixed Playlist",
                playlistItemCount: 2,
                webpageURL: "https://www.youtube.com/playlist?list=PL123"
            ),
            selection: VariantSelection(includeAudio: true, videoQuality: nil)
        )

        let outcome = await coordinator.archiveItem(item, settings: settings, replaceExisting: false) { _, _ in }
        #expect(outcome.status == .partial)
        #expect(outcome.errorCode == "authentication_required")
    }
}

@Suite("Watchlist")
struct WatchlistTests {
    @Test("WatchlistURLNormalizer normalizes channels/playlists and rejects standalone YouTube videos")
    func urlNormalization() {
        #expect(
            WatchlistURLNormalizer.normalize("https://www.youtube.com/@MKBHD")
                == .success(NormalizedWatchlistTarget(
                    url: "https://www.youtube.com/@MKBHD/videos",
                    canonicalIdentity: "https://www.youtube.com/@mkbhd/videos",
                    sourceKind: .channel
                ))
        )
        #expect(
            WatchlistURLNormalizer.normalize("https://m.youtube.com/@mkbhd/shorts?si=abc")
                == .success(NormalizedWatchlistTarget(
                    url: "https://www.youtube.com/@mkbhd/shorts",
                    canonicalIdentity: "https://www.youtube.com/@mkbhd/shorts",
                    sourceKind: .channel
                ))
        )
        #expect(
            WatchlistURLNormalizer.normalize("https://www.youtube.com/channel/UCBJycsmduvYEL83R_U4JriQ")
                == .success(NormalizedWatchlistTarget(
                    url: "https://www.youtube.com/channel/UCBJycsmduvYEL83R_U4JriQ/videos",
                    canonicalIdentity: "https://www.youtube.com/channel/UCBJycsmduvYEL83R_U4JriQ/videos",
                    sourceKind: .channel
                ))
        )
        #expect(
            WatchlistURLNormalizer.normalize("https://www.youtube.com/watch?v=abc123&list=PLxyz999&index=3")
                == .success(NormalizedWatchlistTarget(
                    url: "https://www.youtube.com/playlist?list=PLxyz999",
                    canonicalIdentity: "https://www.youtube.com/playlist?list=PLxyz999",
                    sourceKind: .playlist
                ))
        )
        #expect(
            WatchlistURLNormalizer.normalize("https://youtu.be/abc123?list=PLxyz999")
                == .success(NormalizedWatchlistTarget(
                    url: "https://www.youtube.com/playlist?list=PLxyz999",
                    canonicalIdentity: "https://www.youtube.com/playlist?list=PLxyz999",
                    sourceKind: .playlist
                ))
        )
        #expect(WatchlistURLNormalizer.normalize("https://www.youtube.com/watch?v=abc123") == .failure(.singleVideoNotSupported))
        #expect(WatchlistURLNormalizer.normalize("https://youtu.be/abc123") == .failure(.singleVideoNotSupported))
        #expect(WatchlistURLNormalizer.normalize("https://www.youtube.com/shorts/abc123") == .failure(.singleVideoNotSupported))
        #expect(WatchlistURLNormalizer.normalize("--flag-injection") == .failure(.invalidURL))

        // Percent-encoded spaces and UTF-8 handles must remain valid percent-encoded HTTP(S) URLs.
        if case .success(let spacedChannel) = WatchlistURLNormalizer.normalize("https://www.youtube.com/c/My%20Channel") {
            #expect(URLParser.isValidHTTPURL(spacedChannel.url))
            #expect(spacedChannel.url == "https://www.youtube.com/c/My%20Channel/videos")
        } else {
            Issue.record("Expected percent-encoded channel URL to normalize cleanly")
        }
        if case .success(let spacedPlaylist) = WatchlistURLNormalizer.normalize("https://www.youtube.com/playlist?list=PL%20123") {
            #expect(URLParser.isValidHTTPURL(spacedPlaylist.url))
            #expect(spacedPlaylist.url == "https://www.youtube.com/playlist?list=PL%20123")
        } else {
            Issue.record("Expected percent-encoded playlist URL to normalize cleanly")
        }
        if case .success(let unicodeHandle) = WatchlistURLNormalizer.normalize("https://www.youtube.com/@%E5%A4%A7%E5%98%BB%E5%93%88") {
            #expect(URLParser.isValidHTTPURL(unicodeHandle.url))
            #expect(unicodeHandle.sourceKind == .channel)
            #expect(unicodeHandle.url.hasSuffix("/videos"))
        } else {
            Issue.record("Expected UTF-8 handle URL to normalize cleanly")
        }
    }

    @Test("WatchlistEntry caps knownVideoIDs at 2000 keeping newest and deduplicating")
    func watchlistKnownIDsCap() {
        let initial = (1...WatchlistEntry.maxKnownVideoIDs).map { "https://www.youtube.com/watch?v=old\($0)" }
        var entry = WatchlistEntry(url: "https://www.youtube.com/@demo/videos", knownVideoIDs: initial)
        #expect(entry.knownVideoIDs.count == WatchlistEntry.maxKnownVideoIDs)

        entry.recordKnownVideoIDs([
            "https://www.youtube.com/watch?v=brandNew1",
            "https://www.youtube.com/watch?v=brandNew1",
            "https://www.youtube.com/watch?v=old1",
        ])
        #expect(entry.knownVideoIDs.count == WatchlistEntry.maxKnownVideoIDs)
        #expect(entry.knownVideoIDs.first == "https://www.youtube.com/watch?v=brandNew1")
        #expect(entry.knownVideoIDs.contains("https://www.youtube.com/watch?v=old1"))
        #expect(!entry.knownVideoIDs.contains("https://www.youtube.com/watch?v=old\(WatchlistEntry.maxKnownVideoIDs)"))
    }

    @Test("YtDlpCommandBuilder builds safe bounded Watchlist fetch arguments")
    func watchlistCommandArguments() {
        let toolchain = ResolvedToolchain(
            ytDlp: ResolvedBinary(url: URL(fileURLWithPath: "/app/yt-dlp"), source: .appBundle),
            ffmpeg: nil,
            ffprobe: nil,
            quickJS: ResolvedBinary(url: URL(fileURLWithPath: "/app/qjs"), source: .appBundle)
        )
        let args = YtDlpCommandBuilder.buildWatchlistFetchArguments(
            url: "https://www.youtube.com/@demo/videos",
            maxItems: 50,
            toolchain: toolchain
        )
        #expect(args.contains("--ignore-config"))
        #expect(args.contains("--no-color"))
        #expect(args.contains("--flat-playlist"))
        #expect(args.contains("--dump-single-json"))
        #expect(args.contains("--playlist-end"))
        if let endIndex = args.firstIndex(of: "--playlist-end") {
            #expect(args[endIndex + 1] == "50")
        }
        #expect(args.contains("--js-runtimes"))
        #expect(args.suffix(2) == ["--", "https://www.youtube.com/@demo/videos"])
    }

    @Test("WatchlistFeedParser unwraps nested channel tabs, resolves bare IDs, and filters tombstones")
    func feedParserDecoding() throws {
        let stdout = """
        WARNING: some benign yt-dlp warning with {braces}
        {"_type":"playlist","title":"Demo Channel - Videos","channel":"Demo Channel","extractor":"youtube:tab","entries":[{"_type":"playlist","title":"Videos","entries":[{"id":"vid00000001","url":"vid00000001","title":"First Video","duration":120,"ie_key":"Youtube"},{"id":"vid00000002","url":"https://www.youtube.com/watch?v=vid00000002&list=PL123","title":"Second Video","duration":240},{"id":"vid00000003","url":"vid00000003","title":"[Private video]"},{"id":"vid00000004","url":"vid00000004","title":"[Deleted video]"},{"id":"vid00000001","url":"https://youtu.be/vid00000001","title":"Duplicate First"}]}]}
        """
        let feed = try WatchlistFeedParser.decodeFeed(
            from: stdout,
            fallbackURL: "https://www.youtube.com/@demo/videos"
        )
        #expect(feed.title == "Demo Channel - Videos")
        #expect(feed.channel == "Demo Channel")
        #expect(feed.sourceKind == .channel)
        #expect(feed.videos.count == 2)
        #expect(feed.videos[0].url == "https://www.youtube.com/watch?v=vid00000001")
        #expect(feed.videos[0].channel == "Demo Channel")
        #expect(feed.videos[1].url == "https://www.youtube.com/watch?v=vid00000002")
    }

    @Test("WatchlistStore persists entries atomically and recovers corrupt files")
    func watchlistStorePersistence() throws {
        let root = try makeTempDir("watchlist-store")
        defer { try? FileManager.default.removeItem(at: root) }

        let fileURL = root.appendingPathComponent("watchlist.json")
        let store = WatchlistStore(fileURL: fileURL)

        let entry = WatchlistEntry(
            url: "https://www.youtube.com/@demo/videos",
            title: "Demo Channel",
            channel: "Demo Channel",
            sourceKind: .channel,
            selection: VariantSelection(includeAudio: true, videoQualities: [.p1080]),
            latestLimit: 5,
            knownVideoIDs: ["https://www.youtube.com/watch?v=vid00000001"]
        )
        try store.save([entry])
        let loaded = store.load()
        #expect(loaded.count == 1)
        #expect(loaded[0].title == "Demo Channel")
        #expect(loaded[0].latestLimit == 5)
        #expect(loaded[0].selection == VariantSelection(includeAudio: true, videoQualities: [.p1080]))
        #expect(loaded[0].knownVideoIDs == ["https://www.youtube.com/watch?v=vid00000001"])

        // Corrupt JSON is backed up and yields an empty list cleanly.
        try Data("{corrupt json".utf8).write(to: fileURL)
        #expect(store.load().isEmpty)
        let files = try FileManager.default.contentsOfDirectory(atPath: root.path)
        #expect(files.contains(where: { $0.hasPrefix("watchlist.json.corrupt-") }))
    }

    @Test("WatchlistService caps new items to latestLimit and deduplicates known, queued, and preset-matched history")
    func watchlistIncrementalCheck() async throws {
        let root = try makeTempDir("watchlist-check")
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let bundleRes = root.appendingPathComponent("BundleRes")
        try makeFakeExecutable(at: bundleRes.appendingPathComponent("bin/yt-dlp"))

        let historyStore = HistoryStore(fileURL: appPaths.historyFile)
        // vid00000002 is archived for 1080p (matches entry selection -> skip).
        // vid00000003 is archived only for MP3 (does NOT satisfy 1080p -> must still enqueue).
        try historyStore.append([
            HistoryRecord(
                itemID: UUID(),
                url: "https://www.youtube.com/watch?v=vid00000002",
                title: "Archived 1080p",
                channel: "Demo",
                mode: .video,
                preset: .video1080p,
                status: .succeeded,
                outputPaths: ["/tmp/a.mp4"]
            ),
            HistoryRecord(
                itemID: UUID(),
                url: "https://www.youtube.com/watch?v=vid00000003",
                title: "Archived MP3 Only",
                channel: "Demo",
                mode: .audio,
                preset: .audioMP3,
                status: .succeeded,
                outputPaths: ["/tmp/b.mp3"]
            ),
        ])

        let feedJSON = """
        {"_type":"playlist","title":"Demo Videos","channel":"Demo","entries":[
          {"id":"vid00000001","url":"vid00000001","title":"Known Already"},
          {"id":"vid00000002","url":"vid00000002","title":"Archived 1080p"},
          {"id":"vid00000003","url":"vid00000003","title":"Archived MP3 Only"},
          {"id":"vid00000004","url":"vid00000004","title":"In Queue Already"},
          {"id":"vid00000005","url":"vid00000005","title":"New 1"},
          {"id":"vid00000006","url":"vid00000006","title":"New 2"},
          {"id":"vid00000007","url":"vid00000007","title":"New 3"},
          {"id":"vid00000008","url":"vid00000008","title":"New 4"},
          {"id":"vid00000009","url":"vid00000009","title":"New 5 (over cap)"}
        ]}
        """
        let fakeRunner = FakeProcessRunner { _, _ in
            ProcessExecutionResult(exitCode: 0, stdout: feedJSON, stderr: "")
        }
        let resolver = BinaryResolver(
            appPaths: appPaths,
            bundleResourceURL: bundleRes,
            vendorBinDirectory: root.appendingPathComponent("none"),
            allowSystemFallback: false
        )
        let service = WatchlistService(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: fakeRunner,
            historyStore: historyStore
        )

        let entry = WatchlistEntry(
            url: "https://www.youtube.com/@demo/videos",
            selection: VariantSelection(includeAudio: false, videoQualities: [.p1080]),
            latestLimit: 5,
            knownVideoIDs: ["https://www.youtube.com/watch?v=vid00000001"]
        )
        let activeQueue: Set<String> = ["https://www.youtube.com/watch?v=vid00000004"]

        let result = await service.checkForUpdates(
            entry: entry,
            settings: AppSettings(),
            activeQueueIdentities: activeQueue
        )

        #expect(result.ok)
        #expect(result.newQueueItems.count == 5)
        #expect(result.newQueueItems.map(\.url) == [
            "https://www.youtube.com/watch?v=vid00000003",
            "https://www.youtube.com/watch?v=vid00000005",
            "https://www.youtube.com/watch?v=vid00000006",
            "https://www.youtube.com/watch?v=vid00000007",
            "https://www.youtube.com/watch?v=vid00000008",
        ])
        #expect(result.newQueueItems.allSatisfy { $0.status == .queued && $0.metadata?.isPlaylist == false })
        #expect(result.updatedEntry.title == "Demo Videos")
        #expect(result.updatedEntry.lastSyncSummary?.newCount == 5)
        #expect(result.updatedEntry.lastSyncSummary?.skippedCount == 3)
        #expect(result.updatedEntry.lastSyncSummary?.cappedRemainingCount == 1)
        // Enqueueing must NOT add to knownVideoIDs so undownloaded items removed from Queue can still be re-queued.
        #expect(result.updatedEntry.knownVideoIDs == ["https://www.youtube.com/watch?v=vid00000001"])

        // While the first 5 remain in activeQueueIdentities, the next check picks up the 1 remaining capped video.
        let activeAfterFirst = activeQueue.union(result.newQueueItems.map { URLParser.canonicalIdentity(for: $0.url) })
        let second = await service.checkForUpdates(
            entry: result.updatedEntry,
            settings: AppSettings(),
            activeQueueIdentities: activeAfterFirst
        )
        #expect(second.ok)
        #expect(second.newQueueItems.map(\.url) == ["https://www.youtube.com/watch?v=vid00000009"])

        // If an undownloaded item is removed from Queue before downloading, checking again surfaces it cleanly.
        let afterRemovingFromQueue = activeAfterFirst.subtracting(["https://www.youtube.com/watch?v=vid00000005"])
        let third = await service.checkForUpdates(
            entry: second.updatedEntry,
            settings: AppSettings(),
            activeQueueIdentities: afterRemovingFromQueue
        )
        #expect(third.ok)
        #expect(third.newQueueItems.map(\.url) == [
            "https://www.youtube.com/watch?v=vid00000005",
            "https://www.youtube.com/watch?v=vid00000009",
        ])
    }

    @Test("WatchlistService markExistingAsArchived baselines existing videos so only future uploads enqueue")
    func watchlistMarkBaselineThenIncremental() async throws {
        let root = try makeTempDir("watchlist-baseline")
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let bundleRes = root.appendingPathComponent("BundleRes")
        try makeFakeExecutable(at: bundleRes.appendingPathComponent("bin/yt-dlp"))

        final class FeedSwitch: @unchecked Sendable {
            var includeNewUpload = false
        }
        let feedSwitch = FeedSwitch()

        let fakeRunner = FakeProcessRunner { _, _ in
            let entriesJSON: String
            if feedSwitch.includeNewUpload {
                entriesJSON = """
                [{"id":"newUpload01","url":"newUpload01","title":"Brand New Episode"},
                 {"id":"oldVideo001","url":"oldVideo001","title":"Old 1"},
                 {"id":"oldVideo002","url":"oldVideo002","title":"Old 2"}]
                """
            } else {
                entriesJSON = """
                [{"id":"oldVideo001","url":"oldVideo001","title":"Old 1"},
                 {"id":"oldVideo002","url":"oldVideo002","title":"Old 2"}]
                """
            }
            let stdout = #"{"_type":"playlist","title":"Creator Videos","channel":"Creator","entries":"# + entriesJSON + "}"
            return ProcessExecutionResult(exitCode: 0, stdout: stdout, stderr: "")
        }

        let resolver = BinaryResolver(
            appPaths: appPaths,
            bundleResourceURL: bundleRes,
            vendorBinDirectory: root.appendingPathComponent("none"),
            allowSystemFallback: false
        )
        let service = WatchlistService(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: fakeRunner
        )

        let entry = WatchlistEntry(url: "https://www.youtube.com/@creator/videos")
        let baseline = await service.markExistingAsArchived(entry: entry, settings: AppSettings())
        #expect(baseline.ok)
        #expect(baseline.newQueueItems.isEmpty)
        #expect(baseline.updatedEntry.knownVideoIDs.count == 2)
        #expect(baseline.updatedEntry.lastSyncSummary?.action == .markedBaseline)

        // Immediate check with no new uploads yields 0 items.
        let noopCheck = await service.checkForUpdates(entry: baseline.updatedEntry, settings: AppSettings())
        #expect(noopCheck.ok)
        #expect(noopCheck.newQueueItems.isEmpty)

        // After a new upload appears at the top, only that upload is enqueued.
        feedSwitch.includeNewUpload = true
        let incremental = await service.checkForUpdates(entry: noopCheck.updatedEntry, settings: AppSettings())
        #expect(incremental.ok)
        #expect(incremental.newQueueItems.count == 1)
        #expect(incremental.newQueueItems[0].url == "https://www.youtube.com/watch?v=newUpload01")
        #expect(incremental.newQueueItems[0].metadata?.title == "Brand New Episode")
    }

    @Test("WatchlistService refreshMetadata uses playlist-end 1 and checkForUpdates reports cancel/timeout/auth errors")
    func watchlistRefreshAndErrorPaths() async throws {
        let root = try makeTempDir("watchlist-errors")
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let bundleRes = root.appendingPathComponent("BundleRes")
        try makeFakeExecutable(at: bundleRes.appendingPathComponent("bin/yt-dlp"))

        final class ModeBox: @unchecked Sendable {
            var mode: String = "metadata"
        }
        let box = ModeBox()

        let fakeRunner = FakeProcessRunner { _, _ in
            switch box.mode {
            case "metadata":
                let stdout = #"{"_type":"playlist","title":"Fresh Title","channel":"Fresh Channel","entries":[{"id":"one11111111","url":"one11111111","title":"Latest"}]}"#
                return ProcessExecutionResult(exitCode: 0, stdout: stdout, stderr: "")
            case "cancel":
                return ProcessExecutionResult(exitCode: -1, stdout: "", stderr: "", wasCancelled: true)
            case "timeout":
                return ProcessExecutionResult(exitCode: -1, stdout: "", stderr: "", didTimeOut: true)
            default:
                return ProcessExecutionResult(exitCode: 1, stdout: "", stderr: "ERROR: Sign in to confirm you're not a bot.")
            }
        }

        let resolver = BinaryResolver(
            appPaths: appPaths,
            bundleResourceURL: bundleRes,
            vendorBinDirectory: root.appendingPathComponent("none"),
            allowSystemFallback: false
        )
        let service = WatchlistService(appPaths: appPaths, binaryResolver: resolver, processRunner: fakeRunner)

        let entry = WatchlistEntry(url: "https://www.youtube.com/@fresh/videos")
        let refreshed = await service.refreshMetadata(for: entry, settings: AppSettings())
        #expect(refreshed.title == "Fresh Title")
        #expect(refreshed.channel == "Fresh Channel")
        #expect(refreshed.knownVideoIDs.isEmpty)
        #expect(refreshed.lastCheckedAt == nil)
        let firstReq = await fakeRunner.requests().first
        if let endIdx = firstReq?.arguments.firstIndex(of: "--playlist-end") {
            #expect(firstReq?.arguments[endIdx + 1] == "1")
        } else {
            Issue.record("Expected --playlist-end 1 on refreshMetadata")
        }

        box.mode = "cancel"
        let cancelled = await service.checkForUpdates(entry: refreshed, settings: AppSettings())
        #expect(!cancelled.ok)
        #expect(cancelled.errorCode == "cancelled")

        box.mode = "timeout"
        let timedOut = await service.checkForUpdates(entry: refreshed, settings: AppSettings())
        #expect(!timedOut.ok)
        #expect(timedOut.errorCode == "timeout")

        box.mode = "auth"
        let authFailed = await service.checkForUpdates(entry: refreshed, settings: AppSettings())
        #expect(!authFailed.ok)
        #expect(authFailed.errorCode == "authentication_required")
        #expect(authFailed.updatedEntry.lastSyncSummary?.errorCode == "authentication_required")
    }
}

@Suite("YouTube Search")
struct YouTubeSearchTests {
    @Test("YtDlpCommandBuilder builds sanitized ytsearch arguments without user cookies")
    func searchCommandArguments() {
        let toolchain = ResolvedToolchain(
            ytDlp: ResolvedBinary(url: URL(fileURLWithPath: "/app/yt-dlp"), source: .appBundle),
            ffmpeg: nil,
            ffprobe: nil,
            quickJS: ResolvedBinary(url: URL(fileURLWithPath: "/app/qjs"), source: .appBundle)
        )
        let args = YtDlpCommandBuilder.buildYouTubeSearchArguments(
            query: "  --exec  lofi\nbeats  ",
            limit: 99,
            toolchain: toolchain
        )
        #expect(args.contains("--ignore-config"))
        #expect(args.contains("--no-color"))
        #expect(args.contains("--flat-playlist"))
        #expect(args.contains("--dump-single-json"))
        #expect(args.contains("--js-runtimes"))
        #expect(!args.contains(where: { $0.hasPrefix("--cookies") }))
        #expect(args.suffix(2) == ["--", "ytsearch25:--exec lofi beats"])
    }

    @Test("YouTubeSearchParser decodes real ytsearch JSON, filters playlists/channels/tombstones, and normalizes channels")
    func searchParserDecoding() throws {
        let stdout = """
        WARNING: benign warning with {braces}
        {"id":"Me at the zoo","title":"Me at the zoo","_type":"playlist","entries":[{"_type":"url","ie_key":"Youtube","id":"jNQXAC9IVRw","url":"https://www.youtube.com/watch?v=jNQXAC9IVRw","title":"Me at the zoo","duration":19,"channel_id":"UC4QobU6STFB0P71PMvOGN5A","channel":"jawed","channel_url":"https://www.youtube.com/channel/UC4QobU6STFB0P71PMvOGN5A","uploader":"jawed","uploader_url":"https://www.youtube.com/@jawed","thumbnails":[{"url":"https://i.ytimg.com/vi/jNQXAC9IVRw/hqdefault.jpg"}],"view_count":453256676,"live_status":null},{"id":"live0000001","url":"live0000001","title":"Live Stream","channel":"Radio","channel_id":"UCRadio123456","live_status":"is_live"},{"_type":"playlist","id":"PLskip123","url":"https://www.youtube.com/playlist?list=PLskip123","title":"A Playlist"},{"_type":"url","ie_key":"YoutubeTab","id":"UCskip123","url":"https://www.youtube.com/@somechannel","title":"A Channel Tab"},{"_type":"url","id":"badchan","url":"https://www.youtube.com/@anotherchannel","title":"Channel URL"},{"id":"del00000001","url":"del00000001","title":"[Deleted video]"}]}
        """
        let response = try YouTubeSearchParser.decodeResults(from: stdout, query: "Me at the zoo")
        #expect(response.query == "Me at the zoo")
        #expect(response.results.count == 2)

        let first = response.results[0]
        #expect(first.id == "jNQXAC9IVRw")
        #expect(first.url == "https://www.youtube.com/watch?v=jNQXAC9IVRw")
        #expect(first.channel == "jawed")
        #expect(first.channelURL == "https://www.youtube.com/@jawed/videos")
        #expect(first.channelCanonicalIdentity == "https://www.youtube.com/@jawed/videos")
        #expect(first.durationSeconds == 19)
        #expect(first.viewCount == 453_256_676)
        #expect(first.isLive == false)

        let queueItem = first.toQueueItem(selection: VariantSelection(includeAudio: true, videoQualities: [.p1080]))
        #expect(queueItem.status == .queued)
        #expect(queueItem.metadata?.title == "Me at the zoo")
        #expect(queueItem.metadata?.channel == "jawed")
        #expect(queueItem.metadata?.isPlaylist == false)

        let second = response.results[1]
        #expect(second.channelURL == "https://www.youtube.com/channel/UCRadio123456/videos")
        #expect(second.isLive == true)
    }

    @Test("YouTubeSearchService executes yt-dlp search, rejects empty query, and classifies auth errors")
    func searchServiceExecution() async throws {
        let root = try makeTempDir("yt-search-service")
        defer { try? FileManager.default.removeItem(at: root) }

        let appPaths = AppPaths(appSupportDirectory: root.appendingPathComponent("AppSupport"))
        let bundleRes = root.appendingPathComponent("BundleRes")
        try makeFakeExecutable(at: bundleRes.appendingPathComponent("bin/yt-dlp"))

        let fakeRunner = FakeProcessRunner { request, _ in
            let queryArg = request.arguments.last ?? ""
            if queryArg.contains("authfail") {
                return ProcessExecutionResult(
                    exitCode: 1,
                    stdout: "",
                    stderr: "ERROR: Sign in to confirm you're not a bot."
                )
            }
            if queryArg.contains("cancelfail") {
                return ProcessExecutionResult(exitCode: -1, stdout: "", stderr: "", wasCancelled: true)
            }
            if queryArg.contains("timeoutfail") {
                return ProcessExecutionResult(exitCode: -1, stdout: "", stderr: "", didTimeOut: true)
            }
            let stdout = #"{"_type":"playlist","entries":[{"id":"abc12345678","url":"https://www.youtube.com/watch?v=abc12345678","title":"Swift Concurrency","channel":"Apple","uploader_url":"https://www.youtube.com/@Apple","duration":600}]}"#
            return ProcessExecutionResult(exitCode: 0, stdout: stdout, stderr: "")
        }

        let resolver = BinaryResolver(
            appPaths: appPaths,
            bundleResourceURL: bundleRes,
            vendorBinDirectory: root.appendingPathComponent("none"),
            allowSystemFallback: false
        )
        let service = YouTubeSearchService(
            appPaths: appPaths,
            binaryResolver: resolver,
            processRunner: fakeRunner
        )

        do {
            _ = try await service.search(query: "   \n ", settings: AppSettings())
            Issue.record("Expected emptyQuery error")
        } catch let error as YouTubeSearchError {
            #expect(error == .emptyQuery)
        }

        let response = try await service.search(query: "Swift Concurrency", limit: 10, settings: AppSettings())
        #expect(response.results.count == 1)
        #expect(response.results[0].title == "Swift Concurrency")
        #expect(response.results[0].channelURL == "https://www.youtube.com/@Apple/videos")

        do {
            _ = try await service.search(query: "authfail", settings: AppSettings())
            Issue.record("Expected auth failure")
        } catch let error as YouTubeSearchError {
            #expect(error.errorCode == "authentication_required")
        }

        do {
            _ = try await service.search(query: "cancelfail", settings: AppSettings())
            Issue.record("Expected cancelled error")
        } catch let error as YouTubeSearchError {
            #expect(error == .cancelled)
        }

        do {
            _ = try await service.search(query: "timeoutfail", settings: AppSettings())
            Issue.record("Expected timeout error")
        } catch let error as YouTubeSearchError {
            #expect(error.errorCode == "timeout")
        }
    }
}
