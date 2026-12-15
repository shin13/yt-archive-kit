// Path: Sources/YTKUI/Views/QueueView.swift
// Brief: Render the URL input bar, drag-and-drop queue rows with format toggles, live progress, and batch controls.

import SwiftUI
import YTKCore

public struct QueueView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isURLFieldFocused: Bool
    @State private var isCompletedCollapsed = false

    public init(state: AppState) {
        self.state = state
    }

    private var l10n: L10n { state.l10n }

    public var body: some View {
        VStack(spacing: 0) {
            urlInputHeader
            Divider()
            queueContent
            Divider()
            bottomActionBar
        }
        .onAppear {
            isURLFieldFocused = true
        }
        .alert(l10n.alreadyArchivedTitle, isPresented: $state.showingReplaceConfirmation) {
            Button(l10n.cancel, role: .cancel) {
                state.dismissReplacePrompt()
            }
            Button(l10n.skipArchived) {
                state.confirmSkipArchivedAndRun()
            }
            Button(l10n.replaceExisting, role: .destructive) {
                state.confirmReplaceAndArchive()
            }
        } message: {
            Text(l10n.alreadyArchivedMessage(state.alreadyArchivedCount))
        }
    }

    private var urlInputHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField(l10n.urlPlaceholder, text: $state.urlInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13.5))
                    .focused($isURLFieldFocused)
                    .onSubmit {
                        state.submitURLInput()
                    }
                    .overlay(alignment: .trailing) {
                        if !state.urlInput.isEmpty {
                            Button {
                                state.urlInput = ""
                                isURLFieldFocused = true
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 8)
                            .help(l10n.clearURLTooltip)
                        }
                    }

                Button(l10n.pasteButton) {
                    state.pasteFromClipboard()
                }
                .controlSize(.regular)
                .help(l10n.pasteTooltip)

                Button(l10n.addButton) {
                    state.submitURLInput()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(state.urlInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 16) {
                Button {
                    state.openFolder(path: state.settings.videoOutputRoot)
                } label: {
                    Label(state.settings.videoOutputRoot, systemImage: "film")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help(l10n.openVideoFolderTooltip)

                Button {
                    state.openFolder(path: state.settings.audioOutputRoot)
                } label: {
                    Label(state.settings.audioOutputRoot, systemImage: "music.note")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .buttonStyle(.plain)
                .help(l10n.openAudioFolderTooltip)

                Spacer()

                if state.toolchain.ytDlp == nil {
                    Label(l10n.ytDlpMissingBadge, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(YTKTheme.statusTint(for: .failed, scheme: colorScheme))
                } else if let version = state.ytDlpVersion {
                    Text("yt-dlp \(version)")
                        .font(.system(size: 11.5).monospaced())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.horizontal, YTKTheme.pagePadding)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var queueContent: some View {
        if state.queue.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "arrow.down.doc")
                    .font(.system(size: 40, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tertiary)
                Text(l10n.emptyQueueTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(l10n.emptyQueueHint)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
        } else {
            let groups = QueueGrouper.group(state.queue)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(groups) { group in
                        VStack(alignment: .leading, spacing: 10) {
                            queueGroupHeader(group)
                            if !(group.kind == .completed && isCompletedCollapsed) {
                                ForEach(group.items) { item in
                                    QueueItemRow(item: item, state: state)
                                }
                            }
                        }
                    }
                }
                .padding(YTKTheme.pagePadding)
            }
        }
    }

    private func queueGroupHeader(_ group: QueueGroup) -> some View {
        HStack(spacing: 8) {
            Image(systemName: groupSymbol(group.kind))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(groupTint(group.kind))

            Text(l10n.queueGroupTitle(group.kind))
                .font(.system(size: 12.5, weight: .semibold))
                .foregroundStyle(.secondary)

            Text("\(group.items.count)")
                .font(.system(size: 11, weight: .semibold).monospacedDigit())
                .padding(.horizontal, 7)
                .padding(.vertical, 1.5)
                .background(YTKTheme.inactivePillFill(for: colorScheme), in: Capsule())
                .foregroundStyle(.secondary)

            Spacer()

            if group.kind == .attention {
                Button(l10n.retryAllIssuesButton) {
                    state.retryAllAttentionItems()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12, weight: .medium))
                .disabled(state.toolchain.ytDlp == nil)
            } else if group.kind == .queued {
                Text(l10n.queuedNextStepHint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)

                Button(l10n.startAllQueuedButton) {
                    state.startAllQueuedItems()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12, weight: .medium))
                .disabled(state.toolchain.ytDlp == nil)
            } else if group.kind == .completed {
                Button(l10n.clearCompleted) {
                    state.clearCompleted()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 12))

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        isCompletedCollapsed.toggle()
                    }
                } label: {
                    Image(systemName: isCompletedCollapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n.toggleCompletedTooltip)
                .help(l10n.toggleCompletedTooltip)
            }
        }
        .padding(.horizontal, 2)
    }

    private func groupSymbol(_ kind: QueueGroupKind) -> String {
        switch kind {
        case .active: return "arrow.down.circle.fill"
        case .inspecting: return "magnifyingglass.circle.fill"
        case .attention: return "exclamationmark.triangle.fill"
        case .queued: return "tray.fill"
        case .completed: return "checkmark.circle.fill"
        }
    }

    private func groupTint(_ kind: QueueGroupKind) -> Color {
        switch kind {
        case .active: return YTKTheme.statusTint(for: .downloading, scheme: colorScheme)
        case .inspecting: return YTKTheme.statusTint(for: .inspecting, scheme: colorScheme)
        case .attention: return YTKTheme.statusTint(for: .failed, scheme: colorScheme)
        case .queued: return .secondary
        case .completed: return YTKTheme.statusTint(for: .succeeded, scheme: colorScheme)
        }
    }

    private var bottomActionBar: some View {
        HStack(spacing: 12) {
            if state.hasActiveDownloads {
                ProgressView()
                    .controlSize(.small)
                Text(l10n.activeDownloadsSummary(
                    active: state.activeDownloadCount,
                    max: state.settings.effectiveMaxConcurrentDownloads
                ))
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            } else {
                Text(l10n.queueCountSummary(state.queue.count))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if state.hasActiveDownloads {
                Button(l10n.cancelAll, role: .destructive) {
                    state.cancelAllDownloads()
                }
            }

            Button {
                state.requestArchiveAll()
            } label: {
                Label(l10n.archiveAllButton(count: state.readyToArchiveCount), systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(state.readyToArchiveCount == 0 || state.toolchain.ytDlp == nil)
        }
        .padding(.horizontal, YTKTheme.pagePadding)
        .padding(.vertical, 14)
    }
}

private struct QueueItemRow: View {
    let item: QueueItem
    let state: AppState
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var colorScheme

    private var l10n: L10n { state.l10n }
    private var statusColor: Color { YTKTheme.statusTint(for: item.status, scheme: colorScheme) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                statusIcon
                    .frame(width: 22, height: 22)

                VStack(alignment: .leading, spacing: 4) {
                    Text(item.displayTitle)
                        .font(.system(size: 13.5, weight: .semibold))
                        .lineLimit(1)
                        .truncationMode(.middle)

                    HStack(spacing: 10) {
                        if let channel = item.metadata?.channel {
                            Label(channel, systemImage: "tv")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if let channel = item.metadata?.channel,
                           let author = item.metadata?.author,
                           !author.isEmpty,
                           author.caseInsensitiveCompare(channel) != .orderedSame
                        {
                            Label(author, systemImage: "person")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        if let count = item.metadata?.playlistItemCount, item.metadata?.isPlaylist == true {
                            Text(l10n.playlistBadge(count))
                                .font(.system(size: 11, weight: .semibold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.purple.opacity(colorScheme == .dark ? 0.24 : 0.12), in: Capsule())
                                .foregroundStyle(colorScheme == .dark ? Color(red: 0.82, green: 0.62, blue: 1.0) : .purple)
                        }
                        Text(l10n.statusLabel(item.status))
                            .font(.system(size: 11.5, weight: .medium))
                            .foregroundStyle(statusColor)
                    }
                }

                Spacer(minLength: 10)

                formatSelectorBar
                rowActionButtons
            }

            if item.status == .downloading {
                progressSection
            }

            if let errorMessage = item.errorMessage, !errorMessage.isEmpty, item.status != .succeeded {
                VStack(alignment: .leading, spacing: 8) {
                    Text(errorMessage)
                        .font(.system(size: 12))
                        .foregroundStyle(statusColor)
                        .lineLimit(2)
                        .help(errorMessage)
                        .textSelection(.enabled)

                    if item.errorCode == "authentication_required" {
                        let guidanceKind = YtDlpDiagnosticClassifier.authGuidanceKind(for: errorMessage)
                        HStack(alignment: .center, spacing: 10) {
                            Text(l10n.authPromptHint(for: guidanceKind, mode: state.settings.auth.mode))
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 8)
                            Button(l10n.authSettingsButton) {
                                state.selectedSettingsTab = .auth
                                openSettings()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.leading, 34)
            }

            if !item.allFailedPlaylistItems.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(item.allFailedPlaylistItems.prefix(4)) { failed in
                        Text(l10n.failedItemLine(index: failed.playlistIndex, title: failed.title ?? failed.url))
                            .font(.system(size: 11.5))
                            .foregroundStyle(YTKTheme.statusTint(for: .partial, scheme: colorScheme))
                            .lineLimit(1)
                    }
                    if item.allFailedPlaylistItems.count > 4 {
                        Text(l10n.moreFailedItems(item.allFailedPlaylistItems.count - 4))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.leading, 34)
            }
        }
        .padding(YTKTheme.cardPadding)
        .background(
            YTKTheme.cardBackground(for: colorScheme),
            in: RoundedRectangle(cornerRadius: YTKTheme.cardRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: YTKTheme.cardRadius, style: .continuous)
                .stroke(YTKTheme.cardBorder(for: colorScheme), lineWidth: 1)
        )
    }

    private var formatSelectorBar: some View {
        let pillsLocked = item.status.isActive || item.status == .succeeded
        return HStack(spacing: 4) {
            FormatPillButton(
                label: "720p",
                isSelected: item.selection.contains(.p720),
                isDisabled: pillsLocked
            ) {
                state.toggleVideoQuality(itemID: item.id, quality: .p720)
            }

            FormatPillButton(
                label: "1080p",
                isSelected: item.selection.contains(.p1080),
                isDisabled: pillsLocked
            ) {
                state.toggleVideoQuality(itemID: item.id, quality: .p1080)
            }

            FormatPillButton(
                label: "MP3",
                isSelected: item.selection.includeAudio,
                isDisabled: pillsLocked
            ) {
                state.toggleAudio(itemID: item.id)
            }
        }
    }

    private var rowActionButtons: some View {
        HStack(spacing: 6) {
            if item.status == .downloading || item.status == .inspecting {
                RowIconButton(symbol: "stop.circle.fill", help: l10n.cancelTooltip, tint: .secondary) {
                    state.cancelItem(itemID: item.id)
                }
            } else if item.status == .queued {
                RowIconButton(
                    symbol: "play.circle.fill",
                    help: l10n.downloadNowTooltip,
                    tint: .accentColor,
                    disabled: state.toolchain.ytDlp == nil
                ) {
                    state.requestArchive(itemID: item.id)
                }
            } else if item.status.canRetry {
                RowIconButton(
                    symbol: "arrow.clockwise.circle",
                    help: l10n.retryTooltip,
                    tint: .primary,
                    disabled: state.toolchain.ytDlp == nil
                ) {
                    state.requestArchive(itemID: item.id)
                }
            }

            if let outputPath = item.primaryOutputPath {
                RowIconButton(symbol: "folder", help: l10n.revealInFinderTooltip, tint: .primary) {
                    state.revealInFinder(path: outputPath)
                }
            }

            RowIconButton(symbol: "trash", help: l10n.removeTooltip, tint: .secondary) {
                state.removeItem(itemID: item.id)
            }
        }
    }

    @ViewBuilder
    private var progressSection: some View {
        let activeVideoTitle = item.progress?.currentItemTitle ?? item.metadata?.title ?? item.displayTitle
        let activeChannel = item.progress?.currentChannel ?? item.metadata?.channel
        let activeAuthor = item.progress?.currentAuthor ?? item.metadata?.displayAuthor

        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Image(systemName: "play.rectangle.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                    Text(l10n.labeled(l10n.videoTitleLabel, activeVideoTitle))
                        .font(.system(size: 12, weight: .medium))
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                HStack(spacing: 14) {
                    if let activeChannel, !activeChannel.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "tv")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Text(l10n.labeled(l10n.channelLabel, activeChannel))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    if let activeAuthor, !activeAuthor.isEmpty {
                        HStack(spacing: 4) {
                            Image(systemName: "person")
                                .font(.system(size: 10.5))
                                .foregroundStyle(.secondary)
                            Text(l10n.labeled(l10n.authorLabel, activeAuthor))
                                .font(.system(size: 11.5))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                YTKTheme.subtleSurface(for: colorScheme),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )

            if let fraction = item.progress?.fractionCompleted {
                ProgressView(value: fraction)
                    .progressViewStyle(.linear)
            } else {
                ProgressView()
                    .progressViewStyle(.linear)
            }

            HStack {
                Spacer()
                let summary = item.progress?.summaryText ?? ""
                Text(summary.isEmpty ? l10n.preparingProgress : summary)
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.leading, 34)
    }

    @ViewBuilder
    private var statusIcon: some View {
        if item.status == .inspecting {
            ProgressView()
                .controlSize(.small)
        } else {
            Image(systemName: YTKTheme.statusSymbol(for: item.status))
                .font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(statusColor)
        }
    }
}

private struct RowIconButton: View {
    let symbol: String
    let help: String
    let tint: Color
    var disabled: Bool = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.45 : 1.0)
        .accessibilityLabel(help)
        .help(help)
    }
}

private struct FormatPillButton: View {
    @Environment(\.colorScheme) private var colorScheme
    let label: String
    let isSelected: Bool
    let isDisabled: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 6.5)
                .padding(.vertical, 3)
                .background(
                    isSelected ? Color.accentColor : YTKTheme.inactivePillFill(for: colorScheme),
                    in: RoundedRectangle(cornerRadius: 5.5, style: .continuous)
                )
                .foregroundStyle(isSelected ? Color.white : Color.primary)
        }
        .buttonStyle(.plain)
        .disabled(isDisabled)
        .opacity(isDisabled ? 0.50 : 1.0)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
