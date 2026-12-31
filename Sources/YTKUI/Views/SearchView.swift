// Path: Sources/YTKUI/Views/SearchView.swift
// Brief: In-app YouTube search powered by bundled yt-dlp with one-click Add to Queue and Follow Channel in Watchlist.

import SwiftUI
import YTKCore

public struct SearchView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.openSettings) private var openSettings
    @FocusState private var isSearchFieldFocused: Bool

    private let limitOptions = [10, 15, 25]

    public init(state: AppState) {
        self.state = state
    }

    private var l10n: L10n { state.l10n }

    public var body: some View {
        VStack(spacing: 0) {
            searchHeader
            if let notice = state.searchNotice {
                Divider()
                noticeBar(notice)
            }
            if let errorMessage = state.searchErrorMessage, !errorMessage.isEmpty {
                Divider()
                errorSection(errorMessage)
            }
            Divider()
            resultsContent
        }
        .onAppear {
            isSearchFieldFocused = true
        }
    }

    private var searchHeader: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                TextField(l10n.searchPlaceholder, text: $state.searchQuery)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 13.5))
                    .focused($isSearchFieldFocused)
                    .onSubmit {
                        state.performYouTubeSearch()
                    }
                    .overlay(alignment: .trailing) {
                        if !state.searchQuery.isEmpty {
                            Button {
                                state.searchQuery = ""
                                isSearchFieldFocused = true
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 8)
                            .help(l10n.clearSearchTooltip)
                        }
                    }

                Picker("", selection: $state.searchResultLimit) {
                    ForEach(limitOptions, id: \.self) { count in
                        Text(l10n.searchResultLimitOption(count)).tag(count)
                    }
                }
                .labelsHidden()
                .frame(width: 105)
                .disabled(state.isSearchingYouTube)

                if state.isSearchingYouTube {
                    Button(l10n.searchStopButton, role: .destructive) {
                        state.cancelYouTubeSearch()
                    }
                    .controlSize(.regular)
                } else {
                    Button {
                        state.performYouTubeSearch()
                    } label: {
                        Label(l10n.searchButton, systemImage: "magnifyingglass")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.regular)
                    .disabled(
                        state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                            || state.toolchain.ytDlp == nil
                    )
                }

                Button(l10n.clearButton) {
                    state.resetYouTubeSearch()
                    isSearchFieldFocused = true
                }
                .controlSize(.regular)
                .disabled(!state.canResetYouTubeSearch)
                .help(l10n.clearSearchTooltip)
            }

            HStack(spacing: 12) {
                if state.isSearchingYouTube {
                    ProgressView()
                        .controlSize(.small)
                    Text(l10n.searchingStatus)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else if let query = state.lastSearchQuery, !state.searchResults.isEmpty {
                    Text(l10n.searchResultSummary(count: state.searchResults.count, query: query))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                } else {
                    Text(l10n.searchInputHint)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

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

    private func noticeBar(_ notice: SearchNotice) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 14))
                .foregroundStyle(YTKTheme.statusTint(for: .succeeded, scheme: colorScheme))
            Text(notice.message)
                .font(.system(size: 12.5))
                .lineLimit(1)
            Spacer()
            if let destination = notice.destinationTab {
                Button(destination == .watchlist ? l10n.viewWatchlistButton : l10n.viewQueueButton) {
                    state.searchNotice = nil
                    state.selectedTab = destination
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
            Button {
                state.searchNotice = nil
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
        .background(YTKTheme.infoBoxFill(for: colorScheme))
    }

    private func errorSection(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(YTKTheme.statusTint(for: .failed, scheme: colorScheme))
                Text(message)
                    .font(.system(size: 12.5))
                    .foregroundStyle(YTKTheme.statusTint(for: .failed, scheme: colorScheme))
                    .lineLimit(2)
                    .help(message)
                    .textSelection(.enabled)
                Spacer()
                Button {
                    state.searchErrorCode = nil
                    state.searchErrorMessage = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .semibold))
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(l10n.dismissTooltip)
                .help(l10n.dismissTooltip)
            }

            if state.searchErrorCode == "authentication_required" {
                let guidanceKind = YtDlpDiagnosticClassifier.authGuidanceKind(for: message)
                HStack(spacing: 10) {
                    Text(l10n.authPromptHint(for: guidanceKind, mode: state.settings.auth.mode))
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button(l10n.authSettingsButton) {
                        state.selectedSettingsTab = .auth
                        openSettings()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
        }
        .padding(.horizontal, YTKTheme.pagePadding)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(colorScheme == .dark ? 0.14 : 0.08))
    }

    @ViewBuilder
    private var resultsContent: some View {
        if state.isSearchingYouTube && state.searchResults.isEmpty {
            VStack(spacing: 12) {
                ProgressView()
                    .controlSize(.regular)
                Text(l10n.searchingStatus)
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
        } else if state.searchResults.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 38, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tertiary)
                Text(
                    state.lastSearchQuery.map { l10n.noSearchResultsTitle($0) }
                        ?? l10n.emptySearchTitle
                )
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                if state.lastSearchQuery == nil {
                    Text(l10n.emptySearchHint)
                        .font(.system(size: 12.5))
                        .foregroundStyle(.tertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 440)
                } else {
                    Button(l10n.resetSearchButton) {
                        state.resetYouTubeSearch()
                        isSearchFieldFocused = true
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(28)
        } else {
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(state.searchResults) { result in
                        SearchResultRow(result: result, state: state)
                    }
                }
                .padding(YTKTheme.pagePadding)
            }
        }
    }
}

private struct SearchResultRow: View {
    let result: YouTubeSearchResult
    let state: AppState
    @Environment(\.colorScheme) private var colorScheme

    private var l10n: L10n { state.l10n }
    private var inQueue: Bool { state.isSearchResultInQueue(result) }
    private var inWatchlist: Bool { state.isSearchResultChannelInWatchlist(result) }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            thumbnailView

            VStack(alignment: .leading, spacing: 5) {
                Text(result.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(2)
                    .help(result.title)

                HStack(spacing: 8) {
                    Label(result.channel, systemImage: "tv")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    if result.isLive {
                        Text(l10n.liveBadge)
                            .font(.system(size: 10.5, weight: .bold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.red.opacity(colorScheme == .dark ? 0.30 : 0.15), in: Capsule())
                            .foregroundStyle(Color.red)
                    } else if let duration = result.durationSeconds, duration > 0 {
                        Text(formattedDuration(duration))
                            .font(.system(size: 11, weight: .medium).monospacedDigit())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(YTKTheme.inactivePillFill(for: colorScheme), in: Capsule())
                            .foregroundStyle(.secondary)
                    }

                    if let views = result.viewCount, views > 0 {
                        Text(l10n.searchViewsCount(views))
                            .font(.system(size: 11.5))
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
            }

            Spacer(minLength: 10)

            HStack(spacing: 6) {
                if inQueue {
                    Label(l10n.inQueueBadge, systemImage: "checkmark.circle.fill")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(YTKTheme.statusTint(for: .succeeded, scheme: colorScheme))
                        .padding(.horizontal, 8)
                } else {
                    Button {
                        state.addSearchResultToQueue(result)
                    } label: {
                        Label(l10n.addToQueueButton, systemImage: "plus.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                    .disabled(result.isLive)
                    .help(result.isLive ? l10n.liveStreamNotQueueableTooltip : "")
                }

                if result.channelURL != nil {
                    if inWatchlist {
                        Label(l10n.inWatchlistBadge, systemImage: "checkmark")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                    } else {
                        Button {
                            state.addSearchResultChannelToWatchlist(result)
                        } label: {
                            Label(l10n.followChannelButton, systemImage: "play.square.stack")
                                .font(.system(size: 12, weight: .medium))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                RowIconButton(
                    symbol: "safari",
                    help: l10n.openInBrowserTooltip,
                    tint: .secondary
                ) {
                    state.openWatchlistURL(result.url)
                }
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

    private var thumbnailView: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(YTKTheme.subtleSurface(for: colorScheme))
            if let raw = result.thumbnailURL, let url = URL(string: raw) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                    default:
                        Image(systemName: "play.rectangle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.tertiary)
                    }
                }
            } else {
                Image(systemName: "play.rectangle.fill")
                    .font(.system(size: 18))
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(width: 96, height: 54)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .stroke(YTKTheme.cardBorder(for: colorScheme), lineWidth: 0.75)
        )
    }

    private func formattedDuration(_ seconds: Double) -> String {
        let total = Int(seconds.rounded())
        let h = total / 3600
        let m = (total % 3600) / 60
        let s = total % 60
        if h > 0 {
            return String(format: "%d:%02d:%02d", h, m, s)
        }
        return String(format: "%d:%02d", m, s)
    }
}
