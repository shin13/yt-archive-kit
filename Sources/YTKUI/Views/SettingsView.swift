// Path: Sources/YTKUI/Views/SettingsView.swift
// Brief: Native 5-tab macOS Settings window separating General, Formats, Auth, Tools, and Updates cleanly.

import SwiftUI
import YTKCore

public struct SettingsView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var languagesText: String = ""
    @State private var showingSignInSheet = false

    public init(state: AppState) {
        self.state = state
    }

    private var l10n: L10n { state.l10n }

    public var body: some View {
        TabView(selection: $state.selectedSettingsTab) {
            generalTab
                .tag(SettingsTab.general)
                .tabItem { Label(l10n.tabGeneral, systemImage: "gearshape") }

            formatsTab
                .tag(SettingsTab.formats)
                .tabItem { Label(l10n.tabFormats, systemImage: "slider.horizontal.3") }

            authTab
                .tag(SettingsTab.auth)
                .tabItem { Label(l10n.tabAuth, systemImage: "person.badge.key") }

            toolsTab
                .tag(SettingsTab.tools)
                .tabItem { Label(l10n.tabTools, systemImage: "wrench.and.screwdriver") }

            updatesTab
                .tag(SettingsTab.updates)
                .tabItem { Label(l10n.tabUpdates, systemImage: "arrow.down.circle") }
        }
        .frame(width: 600, height: 540)
        .preferredColorScheme(state.resolvedColorScheme)
        .onAppear {
            languagesText = state.settings.subtitles.languageSpec
        }
        .sheet(isPresented: $showingSignInSheet) {
            YouTubeSignInSheet(state: state)
        }
    }

    // MARK: - General

    private var generalTab: some View {
        Form {
            Section(l10n.sectionOutputFolders) {
                HStack(spacing: 8) {
                    TextField(l10n.videoFolderLabel, text: $state.settings.videoOutputRoot)
                        .onChange(of: state.settings.videoOutputRoot) { state.persistSettings() }
                    Button(l10n.chooseButton) {
                        if let picked = state.chooseFolder(
                            currentPath: state.settings.videoOutputRoot,
                            title: l10n.videoFolderLabel
                        ) {
                            state.settings.videoOutputRoot = picked
                            state.persistSettings()
                        }
                    }
                    Button(l10n.openButton) {
                        state.openFolder(path: state.settings.videoOutputRoot)
                    }
                }

                HStack(spacing: 8) {
                    TextField(l10n.audioFolderLabel, text: $state.settings.audioOutputRoot)
                        .onChange(of: state.settings.audioOutputRoot) { state.persistSettings() }
                    Button(l10n.chooseButton) {
                        if let picked = state.chooseFolder(
                            currentPath: state.settings.audioOutputRoot,
                            title: l10n.audioFolderLabel
                        ) {
                            state.settings.audioOutputRoot = picked
                            state.persistSettings()
                        }
                    }
                    Button(l10n.openButton) {
                        state.openFolder(path: state.settings.audioOutputRoot)
                    }
                }

                HStack {
                    Text(l10n.defaultFoldersNote)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(l10n.resetFoldersButton) {
                        state.resetOutputFoldersToDefaults()
                    }
                    .controlSize(.small)
                    .disabled(!state.canResetOutputFolders)
                }
            }

            Section(l10n.sectionBehavior) {
                Picker(l10n.languageLabel, selection: $state.settings.language) {
                    ForEach(AppLanguage.allCases) { lang in
                        Text(lang.displayName).tag(lang)
                    }
                }
                .onChange(of: state.settings.language) { state.persistSettings() }

                Picker(l10n.appearancePickerLabel, selection: $state.settings.appearance) {
                    ForEach(AppearanceMode.allCases) { mode in
                        Label(l10n.appearanceLabel(mode), systemImage: mode.symbolName).tag(mode)
                    }
                }
                .onChange(of: state.settings.appearance) { state.persistSettings() }

                Stepper(
                    l10n.concurrentDownloadsLabel(state.settings.effectiveMaxConcurrentDownloads),
                    value: $state.settings.maxConcurrentDownloads,
                    in: AppSettings.minConcurrency...AppSettings.maxConcurrency
                )
                .disabled(state.settings.gentlePacingEnabled)
                .onChange(of: state.settings.maxConcurrentDownloads) { state.persistSettings() }

                VStack(alignment: .leading, spacing: 4) {
                    Toggle(l10n.gentlePacingToggle, isOn: $state.settings.gentlePacingEnabled)
                        .onChange(of: state.settings.gentlePacingEnabled) { state.persistSettings() }
                    Text(l10n.gentlePacingHint)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Toggle(l10n.backgroundNotifyToggle, isOn: $state.settings.notifyOnBackgroundCompletion)
                    .onChange(of: state.settings.notifyOnBackgroundCompletion) {
                        state.persistSettings()
                        state.ensureNotificationAuthorizationIfEnabled()
                    }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Formats

    private var formatsTab: some View {
        Form {
            Section(l10n.sectionDefaultFormat) {
                HStack(spacing: 8) {
                    Text(l10n.presetsLabel)
                    Spacer()
                    Toggle("720p", isOn: Binding(
                        get: { state.settings.defaultSelection.contains(.p720) },
                        set: { _ in
                            state.settings.defaultSelection.toggleVideoQuality(.p720)
                            state.persistSettings()
                        }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)

                    Toggle("1080p", isOn: Binding(
                        get: { state.settings.defaultSelection.contains(.p1080) },
                        set: { _ in
                            state.settings.defaultSelection.toggleVideoQuality(.p1080)
                            state.persistSettings()
                        }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)

                    Toggle("MP3", isOn: Binding(
                        get: { state.settings.defaultSelection.includeAudio },
                        set: { _ in
                            state.settings.defaultSelection.toggleAudio()
                            state.persistSettings()
                        }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)
                }

                Picker(l10n.mp3AudioQualityLabel, selection: $state.settings.mp3AudioQuality) {
                    ForEach(MP3AudioQuality.allCases) { quality in
                        Text(l10n.mp3AudioQualityDisplay(quality)).tag(quality)
                    }
                }
                .onChange(of: state.settings.mp3AudioQuality) {
                    state.persistSettings()
                }

                Text(l10n.defaultFormatNote)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            }

            Section(l10n.sectionSubtitles) {
                Toggle(l10n.downloadSubtitlesToggle, isOn: $state.settings.subtitles.enabled)
                    .onChange(of: state.settings.subtitles.enabled) { state.persistSettings() }

                Toggle(l10n.includeAutoSubsToggle, isOn: $state.settings.subtitles.includeAutoGenerated)
                    .disabled(!state.settings.subtitles.enabled)
                    .onChange(of: state.settings.subtitles.includeAutoGenerated) { state.persistSettings() }

                Picker(l10n.subtitleOutputModeLabel, selection: $state.settings.subtitles.outputMode) {
                    ForEach(SubtitleOutputMode.allCases) { mode in
                        Text(l10n.subtitleOutputModeDisplay(mode)).tag(mode)
                    }
                }
                .disabled(!state.settings.subtitles.enabled)
                .onChange(of: state.settings.subtitles.outputMode) { state.persistSettings() }

                TextField(l10n.subtitleLanguagesLabel, text: $languagesText)
                    .disabled(!state.settings.subtitles.enabled)
                    .onChange(of: languagesText) {
                        state.settings.subtitles.languages = languagesText
                            .split(separator: ",")
                            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        state.persistSettings()
                    }
            }

            Section(l10n.sectionArchivalExtras) {
                Toggle(l10n.saveDescriptionToggle, isOn: $state.settings.archival.saveDescription)
                    .onChange(of: state.settings.archival.saveDescription) { state.persistSettings() }

                Toggle(l10n.saveInfoJSONToggle, isOn: $state.settings.archival.saveInfoJSON)
                    .onChange(of: state.settings.archival.saveInfoJSON) { state.persistSettings() }

                Toggle(l10n.saveThumbnailToggle, isOn: $state.settings.archival.saveThumbnail)
                    .onChange(of: state.settings.archival.saveThumbnail) { state.persistSettings() }

                Text(l10n.archivalExtrasHint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Auth

    private var authTab: some View {
        Form {
            Section(l10n.sectionAuth) {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.blue)
                        .padding(.top, 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(l10n.authGuideTitle)
                            .font(.system(size: 12.5, weight: .semibold))
                        Text(l10n.authGuideBody)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    YTKTheme.infoBoxFill(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .stroke(YTKTheme.infoBoxBorder(for: colorScheme), lineWidth: 1)
                )

                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.cookieSourceLabel)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                    Picker(l10n.cookieSourceLabel, selection: $state.settings.auth.mode) {
                        ForEach(CookieSourceMode.allCases) { mode in
                            Text(l10n.cookieSourceDisplay(mode)).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .onChange(of: state.settings.auth.mode) {
                        state.authTestResult = nil
                        state.persistSettings()
                    }
                }

                switch state.settings.auth.mode {
                case .none:
                    HStack(alignment: .center, spacing: 10) {
                        Text(l10n.authNoneHint)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        Button(l10n.signInButton) {
                            showingSignInSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                case .appSession:
                    HStack(spacing: 10) {
                        Label(
                            state.hasSavedYouTubeSession ? l10n.authSignedInStatus : l10n.authNotSignedInStatus,
                            systemImage: state.hasSavedYouTubeSession ? "checkmark.circle.fill" : "person.crop.circle"
                        )
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(
                            state.hasSavedYouTubeSession
                                ? YTKTheme.statusTint(for: .succeeded, scheme: colorScheme)
                                : .secondary
                        )
                        Spacer()
                        Button(state.hasSavedYouTubeSession ? l10n.signInAgainButton : l10n.signInButton) {
                            showingSignInSheet = true
                        }
                        .buttonStyle(.borderedProminent)
                        if state.hasSavedYouTubeSession {
                            Button(l10n.signOutButton, role: .destructive) {
                                state.clearYouTubeSession()
                            }
                        }
                    }
                    Text(l10n.authAppSessionHint)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                case .browser:
                    Picker(l10n.browserLabel, selection: $state.settings.auth.browser) {
                        ForEach(SupportedBrowser.allCases) { browser in
                            Text(browser.displayName).tag(browser)
                        }
                    }
                    .onChange(of: state.settings.auth.browser) {
                        state.authTestResult = nil
                        state.persistSettings()
                    }

                    HStack(spacing: 8) {
                        TextField(l10n.browserProfilePlaceholder, text: $state.settings.auth.browserProfile)
                            .onChange(of: state.settings.auth.browserProfile) {
                                state.authTestResult = nil
                                state.persistSettings()
                            }
                        Button(l10n.chooseButton) {
                            if let folder = state.chooseFolder(
                                currentPath: "~/Library/Application Support",
                                title: l10n.browserLabel
                            ) {
                                state.settings.auth.browserProfile = folder
                                state.authTestResult = nil
                                state.persistSettings()
                            }
                        }
                    }

                    Text(l10n.browserPermissionHint(state.settings.auth.browser))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                case .file:
                    HStack(spacing: 8) {
                        TextField(l10n.cookiesFilePlaceholder, text: $state.settings.auth.cookieFilePath)
                            .onChange(of: state.settings.auth.cookieFilePath) {
                                state.authTestResult = nil
                                state.persistSettings()
                            }
                        Button(l10n.chooseButton) {
                            if let file = state.chooseFile(title: "cookies.txt") {
                                state.settings.auth.cookieFilePath = file
                                state.authTestResult = nil
                                state.persistSettings()
                            }
                        }
                        if !state.settings.auth.cookieFilePath.isEmpty {
                            Button(l10n.clearButton) {
                                state.settings.auth.cookieFilePath = ""
                                state.authTestResult = nil
                                state.persistSettings()
                            }
                        }
                    }
                    Text(l10n.cookiesFileHint)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 10) {
                    Button {
                        Task { await state.testAuthentication() }
                    } label: {
                        Label(l10n.testAuthButton, systemImage: "checkmark.shield")
                    }
                    .disabled(state.isTestingAuth || state.toolchain.ytDlp == nil)

                    if state.isTestingAuth {
                        ProgressView()
                            .controlSize(.small)
                        Text(l10n.testingAuthStatus)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }

                if let result = state.authTestResult {
                    let resultTint = YTKTheme.statusTint(for: result.ok ? .succeeded : .failed, scheme: colorScheme)
                    let displayText = l10n.localizedAuthResult(result)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .font(.system(size: 14))
                                .foregroundStyle(resultTint)
                            Text(displayText)
                                .font(.system(size: 12.5))
                                .foregroundStyle(resultTint)
                                .textSelection(.enabled)
                        }

                        if result.ok && state.authFailedQueueCount > 0 {
                            HStack(spacing: 10) {
                                Text(l10n.authSuccessNextStepHint)
                                    .font(.system(size: 12))
                                    .foregroundStyle(.secondary)
                                Spacer(minLength: 8)
                                Button(l10n.retryAuthFailedButton(count: state.authFailedQueueCount)) {
                                    state.retryAuthFailedItems()
                                }
                                .buttonStyle(.borderedProminent)
                                .controlSize(.small)
                                .disabled(state.toolchain.ytDlp == nil)
                            }
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Tools

    private var toolsTab: some View {
        Form {
            Section(l10n.sectionBundledHelpers) {
                LabeledContent("yt-dlp") {
                    Text(state.toolchain.ytDlp.map { l10n.binarySourceLabel($0.source) } ?? l10n.notFoundLabel)
                        .foregroundStyle(
                            state.toolchain.ytDlp == nil
                                ? YTKTheme.statusTint(for: .failed, scheme: colorScheme)
                                : .secondary
                        )
                }
                LabeledContent("ffmpeg") {
                    Text(state.toolchain.ffmpeg.map { l10n.binarySourceLabel($0.source) } ?? l10n.notFoundLabel)
                        .foregroundStyle(
                            state.toolchain.ffmpeg == nil
                                ? YTKTheme.statusTint(for: .failed, scheme: colorScheme)
                                : .secondary
                        )
                }
                LabeledContent("ffprobe") {
                    Text(state.toolchain.ffprobe.map { l10n.binarySourceLabel($0.source) } ?? l10n.notFoundLabel)
                        .foregroundStyle(
                            state.toolchain.ffprobe == nil
                                ? YTKTheme.statusTint(for: .failed, scheme: colorScheme)
                                : .secondary
                        )
                }
                LabeledContent("QuickJS (qjs)") {
                    Text(state.toolchain.quickJS.map { l10n.binarySourceLabel($0.source) } ?? l10n.notFoundLabel)
                        .foregroundStyle(
                            state.toolchain.quickJS == nil
                                ? YTKTheme.statusTint(for: .partial, scheme: colorScheme)
                                : .secondary
                        )
                }
            }

            Section(l10n.sectionCustomOverrides) {
                HStack(spacing: 8) {
                    TextField(l10n.customYtDlpPlaceholder, text: $state.settings.customYtDlpPath)
                        .onChange(of: state.settings.customYtDlpPath) { state.persistSettings(refreshTools: true) }
                    Button(l10n.chooseButton) {
                        if let file = state.chooseFile(title: "yt-dlp") {
                            state.settings.customYtDlpPath = file
                            state.persistSettings(refreshTools: true)
                        }
                    }
                    if !state.settings.customYtDlpPath.isEmpty {
                        Button(l10n.clearButton) {
                            state.settings.customYtDlpPath = ""
                            state.persistSettings(refreshTools: true)
                        }
                    }
                }
                HStack(spacing: 8) {
                    TextField(l10n.customFFmpegPlaceholder, text: $state.settings.customFFmpegDirectory)
                        .onChange(of: state.settings.customFFmpegDirectory) { state.persistSettings(refreshTools: true) }
                    Button(l10n.chooseButton) {
                        if let dir = state.chooseFolder(currentPath: "/opt/homebrew/bin", title: "ffmpeg bin") {
                            state.settings.customFFmpegDirectory = dir
                            state.persistSettings(refreshTools: true)
                        }
                    }
                    if !state.settings.customFFmpegDirectory.isEmpty {
                        Button(l10n.clearButton) {
                            state.settings.customFFmpegDirectory = ""
                            state.persistSettings(refreshTools: true)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }

    // MARK: - Updates

    private var updatesTab: some View {
        Form {
            Section(l10n.sectionYTKApp) {
                LabeledContent(l10n.versionLabel) {
                    Text(state.appVersion)
                        .font(.system(size: 13).monospaced())
                }

                Toggle(l10n.checkAppUpdatesOnLaunchToggle, isOn: $state.settings.checkAppUpdatesOnLaunch)
                    .onChange(of: state.settings.checkAppUpdatesOnLaunch) { state.persistSettings() }

                HStack(spacing: 10) {
                    Button(l10n.checkForUpdateButton) {
                        Task { await state.checkForAppUpdate(userInitiated: true) }
                    }
                    .disabled(state.isCheckingAppUpdate)

                    if let appUpdate = state.availableAppUpdate, appUpdate.updateAvailable {
                        Button(l10n.downloadAppVersionButton(appUpdate.latestVersion)) {
                            state.openAppReleasePage()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }

                if let status = state.appUpdateStatusMessage {
                    Text(status)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }

            Section(l10n.sectionYtDlpEngine) {
                LabeledContent(l10n.versionLabel) {
                    Text(state.ytDlpVersion ?? l10n.unavailableLabel)
                        .font(.system(size: 13).monospaced())
                }
                LabeledContent(l10n.sourceLabel) {
                    Text(state.toolchain.ytDlp.map { l10n.binarySourceLabel($0.source) } ?? l10n.notFoundLabel)
                        .foregroundStyle(
                            state.toolchain.ytDlp == nil
                                ? YTKTheme.statusTint(for: .failed, scheme: colorScheme)
                                : .secondary
                        )
                }

                Toggle(l10n.checkOnLaunchToggle, isOn: $state.settings.checkYtDlpUpdatesOnLaunch)
                    .onChange(of: state.settings.checkYtDlpUpdatesOnLaunch) { state.persistSettings() }

                HStack(spacing: 10) {
                    Button(l10n.checkForUpdateButton) {
                        Task { await state.checkForYtDlpUpdate(userInitiated: true) }
                    }
                    .disabled(state.isCheckingUpdate || state.isInstallingUpdate)

                    if let update = state.availableUpdate, update.updateAvailable {
                        Button(l10n.installVersionButton(update.latestVersion)) {
                            Task { await state.installAvailableUpdate() }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(state.isInstallingUpdate)
                    }

                    if state.canResetYtDlpToBundled {
                        Button(l10n.resetToBundledButton) {
                            Task { await state.resetYtDlpToBundled() }
                        }
                        .disabled(state.isInstallingUpdate)
                    }
                }

                if let status = state.updateStatusMessage {
                    Text(status)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .padding(8)
    }
}
