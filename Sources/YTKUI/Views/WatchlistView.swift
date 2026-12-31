// Path: Sources/YTKUI/Views/WatchlistView.swift
// Brief: Manage tracked YouTube channels and playlists with manual incremental sync, latest-N limits, and baseline marking.

import SwiftUI
import YTKCore

public struct WatchlistView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var isURLFieldFocused: Bool
    @State private var pendingBaselineEntry: WatchlistEntry?
    @State private var pendingResetEntry: WatchlistEntry?

    public init(state: AppState) {
        self.state = state
    }

    private var l10n: L10n { state.l10n }

    public var body: some View {
        VStack(spacing: 0) {
            urlInputHeader
            if let notice = state.watchlistNotice {
                Divider()
                noticeBar(notice)
            }
            Divider()
            watchlistContent
            Divider()
            bottomActionBar
        }
        .onAppear {
            isURLFieldFocused = true
        }
        .alert(
            l10n.watchlistMarkExistingConfirmTitle,
            isPresented: Binding(
                get: { pendingBaselineEntry != nil },
                set: { if !$0 { pendingBaselineEntry = nil } }
            ),
            presenting: pendingBaselineEntry
        ) { entry in
            Button(l10n.cancel, role: .cancel) {
                pendingBaselineEntry = nil
            }
            Button(l10n.watchlistMarkExistingConfirmAction) {
                pendingBaselineEntry = nil
                state.markWatchlistExistingAsArchived(entryID: entry.id)
            }
        } message: { entry in
            Text(l10n.watchlistMarkExistingConfirmMessage(title: entry.displayTitle))
        }
        .alert(
            l10n.watchlistResetConfirmTitle,
            isPresented: Binding(
                get: { pendingResetEntry != nil },
                set: { if !$0 { pendingResetEntry = nil } }
            ),
            presenting: pendingResetEntry
        ) { entry in
            Button(l10n.cancel, role: .cancel) {
                pendingResetEntry = nil
            }
            Button(l10n.watchlistResetConfirmAction, role: .destructive) {
                pendingResetEntry = nil
                state.clearWatchlistKnownVideos(entryID: entry.id)
            }
        } message: { entry in
            Text(l10n.watchlistResetConfirmMessage(title: entry.displayTitle, count: entry.knownVideoIDs.count))
        }
    }

    private var urlInputHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField(l10n.watchlistPlaceholder, text: $state.watchlistURLInput)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13.5))
                    .focused($isURLFieldFocused)
                    .onSubmit {
                        state.submitWatchlistURLInput()
                    }
                    .overlay(alignment: .trailing) {
                        if !state.watchlistURLInput.isEmpty {
                            Button {
                                state.watchlistURLInput = ""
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
                    state.pasteWatchlistFromClipboard()
                }
                .controlSize(.regular)
                .help(l10n.pasteTooltip)

                Button(l10n.addButton) {
                    state.submitWatchlistURLInput()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
                .disabled(state.watchlistURLInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            HStack(spacing: 12) {
                Text(l10n.watchlistInputHint)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer()

                if state.toolchain.ytDlp == nil {
                    Label(l10n.ytDlpMissingBadge, systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(YTKTheme.statusTint(for: .failed, scheme: colorScheme))
                }
            }
        }
        .padding(.horizontal, YTKTheme.pagePadding)
        .padding(.vertical, 16)
    }

    private func noticeBar(_ notice: WatchlistNotice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: notice.isWarning ? "exclamationmark.triangle.fill" : (notice.addedToQueueCount > 0 ? "checkmark.circle.fill" : "info.circle.fill"))
                .font(.system(size: 14))
                .foregroundStyle(
                    notice.isWarning
                        ? Color.orange
                        : (notice.addedToQueueCount > 0
                            ? YTKTheme.statusTint(for: .succeeded, scheme: colorScheme)
                            : Color.accentColor)
                )
            Text(notice.message)
                .font(.system(size: 12.5))
                .lineLimit(2)
            Spacer()
            if notice.addedToQueueCount > 0 {
                Button(l10n.viewQueueButton) {
                    state.watchlistNotice = nil
                    state.selectedTab = .queue
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            Button {
                state.watchlistNotice = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(l10n.dismissTooltip)
            .help(l10n.dismissTooltip)
        }
        .padding(.horizontal, YTKTheme.pagePadding)
        .padding(.vertical, 10)
        .background(
            notice.isWarning
                ? Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.08)
                : YTKTheme.infoBoxFill(for: colorScheme)
        )
    }

    @ViewBuilder
    private var watchlistContent: some View {
        if state.watchlist.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "play.square.stack")
                    .font(.system(size: 40, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tertiary)
                Text(l10n.emptyWatchlistTitle)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                Text(l10n.emptyWatchlistHint)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.tertiary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 440)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
        } else {
            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(state.watchlist) { entry in
                        WatchlistEntryRow(
                            entry: entry,
                            state: state,
                            onRequestMarkExisting: {
                                pendingBaselineEntry = entry
                            },
                            onRequestResetSkipped: {
                                pendingResetEntry = entry
                            }
                        )
                    }
                }
                .padding(YTKTheme.pagePadding)
            }
        }
    }

    private var bottomActionBar: some View {
        HStack(spacing: 12) {
            if state.watchlistBatchTotal > 0 {
                ProgressView()
                    .controlSize(.small)
                Text(l10n.watchlistCheckingProgress(
                    completed: state.watchlistBatchCompleted,
                    total: state.watchlistBatchTotal
                ))
                .font(.system(size: 12.5))
                .foregroundStyle(.secondary)
            } else if state.isCheckingWatchlist {
                ProgressView()
                    .controlSize(.small)
                Text(l10n.watchlistCheckingSingle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            } else {
                Text(l10n.watchlistCountSummary(state.watchlist.count))
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if state.isCheckingWatchlist {
                Button(l10n.cancelChecksButton, role: .destructive) {
                    state.cancelWatchlistChecks()
                }
            }

            Button {
                state.checkAllWatchlistEntries()
            } label: {
                Label(l10n.watchlistCheckAllButton, systemImage: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.regular)
            .disabled(state.watchlist.isEmpty || state.isCheckingWatchlist || state.toolchain.ytDlp == nil)
        }
        .padding(.horizontal, YTKTheme.pagePadding)
        .padding(.vertical, 14)
    }
}

private struct WatchlistEntryRow: View {
    let entry: WatchlistEntry
    let state: AppState
    let onRequestMarkExisting: () -> Void
    let onRequestResetSkipped: () -> Void
    @Environment(\.openSettings) private var openSettings
    @Environment(\.colorScheme) private var colorScheme

    private var l10n: L10n { state.l10n }
    private var isChecking: Bool { state.checkingWatchlistEntryIDs.contains(entry.id) }
    private var isLocked: Bool { state.isWatchlistEntryLocked(entry.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                leadingIcon
                    .frame(width: 22)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(entry.displayTitle)
                            .font(.system(size: 13.5, weight: .semibold))
                            .lineLimit(1)

                        Text(entry.sourceKind == .channel ? l10n.watchlistChannelBadge : l10n.watchlistPlaylistBadge)
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 6.5)
                            .padding(.vertical, 2)
                            .background(YTKTheme.inactivePillFill(for: colorScheme), in: Capsule())
                            .foregroundStyle(.secondary)
                    }

                    Text(entry.url)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }

                Spacer(minLength: 10)

                HStack(spacing: 6) {
                    Button {
                        state.checkWatchlistEntry(entryID: entry.id)
                    } label: {
                        Label(l10n.watchlistCheckNowButton, systemImage: "arrow.clockwise")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isLocked || state.toolchain.ytDlp == nil)

                    Button(l10n.watchlistMarkExistingButton) {
                        onRequestMarkExisting()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(isLocked || state.toolchain.ytDlp == nil)
                    .help(l10n.watchlistMarkExistingTooltip)

                    RowIconButton(
                        symbol: "safari",
                        help: l10n.openInBrowserTooltip,
                        tint: .secondary
                    ) {
                        state.openWatchlistURL(entry.url)
                    }

                    RowIconButton(
                        symbol: "trash",
                        help: l10n.removeTooltip,
                        tint: .secondary,
                        disabled: state.isWatchlistBatchRunning
                    ) {
                        state.removeWatchlistEntry(entryID: entry.id)
                    }
                }
            }

            HStack(spacing: 12) {
                formatSelectorBar

                HStack(spacing: 4) {
                    Text(l10n.watchlistLatestLimitLabel(entry.clampedLatestLimit))
                        .font(.system(size: 11.5, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Stepper(
                        "",
                        value: Binding(
                            get: { entry.clampedLatestLimit },
                            set: { state.setWatchlistLatestLimit(entryID: entry.id, limit: $0) }
                        ),
                        in: WatchlistEntry.minLatestLimit...WatchlistEntry.maxLatestLimit
                    )
                    .labelsHidden()
                    .controlSize(.small)
                    .disabled(isLocked)
                }
                .help(l10n.watchlistLatestLimitTooltip)

                Spacer(minLength: 8)
            }
            .padding(.leading, 34)

            statusMetadataLine
                .padding(.leading, 34)

            if let summary = entry.lastSyncSummary, summary.isError, let message = summary.errorMessage, !message.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(message)
                        .font(.system(size: 12))
                        .foregroundStyle(YTKTheme.statusTint(for: .failed, scheme: colorScheme))
                        .lineLimit(2)
                        .help(message)
                        .textSelection(.enabled)

                    if summary.errorCode == "authentication_required" {
                        let guidanceKind = YtDlpDiagnosticClassifier.authGuidanceKind(for: message)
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

    @ViewBuilder
    private var leadingIcon: some View {
        if isChecking {
            ProgressView()
                .controlSize(.small)
        } else {
            Image(systemName: entry.sourceKind == .channel ? "tv" : "music.note.list")
                .font(.system(size: 15, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(iconTint)
        }
    }

    private var iconTint: Color {
        if let summary = entry.lastSyncSummary, summary.isError {
            return YTKTheme.statusTint(for: .failed, scheme: colorScheme)
        }
        return Color.accentColor
    }

    private var formatSelectorBar: some View {
        HStack(spacing: 4) {
            FormatPillButton(
                label: "720p",
                isSelected: entry.selection.contains(.p720),
                isDisabled: isLocked
            ) {
                state.toggleWatchlistVideoQuality(entryID: entry.id, quality: .p720)
            }

            FormatPillButton(
                label: "1080p",
                isSelected: entry.selection.contains(.p1080),
                isDisabled: isLocked
            ) {
                state.toggleWatchlistVideoQuality(entryID: entry.id, quality: .p1080)
            }

            FormatPillButton(
                label: "MP3",
                isSelected: entry.selection.includeAudio,
                isDisabled: isLocked
            ) {
                state.toggleWatchlistAudio(entryID: entry.id)
            }
        }
    }

    private var statusMetadataLine: some View {
        HStack(spacing: 8) {
            if let summary = entry.lastSyncSummary, !summary.isError {
                Text(syncSummaryText(summary))
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(
                        summary.newCount > 0
                            ? YTKTheme.statusTint(for: .succeeded, scheme: colorScheme)
                            : .secondary
                    )
                    .lineLimit(1)
                Text("•")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }

            Text(l10n.watchlistTrackedCount(entry.knownVideoIDs.count))
                .font(.system(size: 11.5).monospacedDigit())
                .foregroundStyle(.secondary)

            if !entry.knownVideoIDs.isEmpty {
                Button(l10n.watchlistResetSkippedButton) {
                    onRequestResetSkipped()
                }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .disabled(isLocked)
                .help(l10n.watchlistResetSkippedTooltip)
            }

            Spacer(minLength: 8)

            if let lastCheckedAt = entry.lastCheckedAt {
                Text(l10n.watchlistLastChecked(formattedDate(lastCheckedAt)))
                    .font(.system(size: 11.5).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            } else {
                Text(l10n.watchlistNeverChecked)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
    }

    private func syncSummaryText(_ summary: WatchlistSyncSummary) -> String {
        switch summary.action {
        case .markedBaseline:
            return l10n.watchlistBaselineMarked(summary.skippedCount)
        case .checked:
            if summary.newCount == 0 {
                return l10n.watchlistUpToDate
            }
            if summary.cappedRemainingCount > 0 {
                return l10n.watchlistAddedAndCapped(
                    added: summary.newCount,
                    remaining: summary.cappedRemainingCount
                )
            }
            return l10n.watchlistAddedCount(summary.newCount)
        }
    }

    private func formattedDate(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(date: .numeric, time: .shortened, locale: l10n.locale))
    }
}
