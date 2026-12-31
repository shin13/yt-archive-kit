// Path: Sources/YTKUI/Views/MainWindowView.swift
// Brief: Root NavigationSplitView hosting branded sidebar, Queue/History tabs, update banner, and appearance controls.

import SwiftUI
import UniformTypeIdentifiers
import YTKCore

public struct MainWindowView: View {
    @Bindable var state: AppState
    @Environment(\.colorScheme) private var colorScheme
    @State private var isDropTargeted = false

    public init(state: AppState) {
        self.state = state
    }

    private var l10n: L10n { state.l10n }

    public var body: some View {
        NavigationSplitView {
            VStack(spacing: 0) {
                sidebarHeader
                List(SidebarTab.allCases, selection: $state.selectedTab) { tab in
                    HStack(spacing: 10) {
                        Image(systemName: tab.symbolName)
                            .font(.system(size: 14, weight: .medium))
                            .symbolRenderingMode(.hierarchical)
                            .frame(width: 20)
                        Text(sidebarLabel(for: tab))
                            .font(.system(size: 13.5, weight: .medium))
                        Spacer()
                        if tab == .queue && !state.queue.isEmpty {
                            sidebarCountBadge(count: state.queue.count, highlighted: state.hasActiveDownloads)
                        } else if tab == .search && !state.searchResults.isEmpty {
                            sidebarCountBadge(count: state.searchResults.count, highlighted: state.isSearchingYouTube)
                        } else if tab == .watchlist && !state.watchlist.isEmpty {
                            sidebarCountBadge(count: state.watchlist.count, highlighted: state.isCheckingWatchlist)
                        } else if tab == .history && !state.history.isEmpty {
                            sidebarCountBadge(count: state.history.count, highlighted: false)
                        }
                    }
                    .padding(.vertical, 8)
                    .tag(tab)
                }
                .listStyle(.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 185, ideal: 210, max: 245)
        } detail: {
            VStack(spacing: 0) {
                if let appUpdate = state.availableAppUpdate, appUpdate.updateAvailable, !state.appUpdateBannerDismissed {
                    appUpdateBanner(appUpdate)
                    Divider()
                }
                if let update = state.availableUpdate, update.updateAvailable, !state.updateBannerDismissed {
                    updateBanner(update)
                    Divider()
                }
                if let bannerError = state.bannerError {
                    errorBanner(bannerError)
                    Divider()
                }
                switch state.selectedTab {
                case .queue:
                    QueueView(state: state)
                case .search:
                    SearchView(state: state)
                case .watchlist:
                    WatchlistView(state: state)
                case .history:
                    HistoryView(state: state)
                }
            }
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(minWidth: 820, minHeight: 540)
        .preferredColorScheme(state.resolvedColorScheme)
        .onDrop(of: [.url, .plainText], isTargeted: $isDropTargeted) { providers in
            handleWindowDrop(providers: providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7]))
                    .background(Color.accentColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .padding(10)
                    .allowsHitTesting(false)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button {
                    state.settings.appearance = state.settings.appearance.next
                    state.persistSettings()
                } label: {
                    Image(systemName: state.settings.appearance.symbolName)
                        .font(.system(size: 14, weight: .medium))
                }
                .accessibilityLabel(l10n.appearanceTooltip(state.settings.appearance))
                .help(l10n.appearanceTooltip(state.settings.appearance))

                SettingsLink {
                    Image(systemName: "gearshape")
                        .font(.system(size: 14, weight: .medium))
                }
                .accessibilityLabel(l10n.settingsTooltip)
                .help(l10n.settingsTooltip)
            }
        }
        .task {
            await state.bootstrap()
        }
    }

    private func handleWindowDrop(providers: [NSItemProvider]) -> Bool {
        var handled = false
        for provider in providers {
            if provider.canLoadObject(ofClass: URL.self) {
                handled = true
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url else { return }
                    Task { @MainActor in
                        if state.selectedTab == .watchlist {
                            _ = state.addWatchlistEntries(from: url.absoluteString)
                        } else {
                            state.selectedTab = .queue
                            _ = state.addURLs(from: url.absoluteString)
                        }
                    }
                }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                handled = true
                provider.loadItem(forTypeIdentifier: UTType.plainText.identifier, options: nil) { item, _ in
                    let text: String?
                    if let string = item as? String {
                        text = string
                    } else if let data = item as? Data {
                        text = String(data: data, encoding: .utf8)
                    } else {
                        text = nil
                    }
                    guard let text else { return }
                    Task { @MainActor in
                        if state.selectedTab == .watchlist {
                            _ = state.addWatchlistEntries(from: text)
                        } else {
                            state.selectedTab = .queue
                            _ = state.addURLs(from: text)
                        }
                    }
                }
            }
        }
        return handled
    }

    private func sidebarLabel(for tab: SidebarTab) -> String {
        switch tab {
        case .queue: return l10n.sidebarQueue
        case .search: return l10n.sidebarSearch
        case .watchlist: return l10n.sidebarWatchlist
        case .history: return l10n.sidebarHistory
        }
    }

    private func sidebarCountBadge(count: Int, highlighted: Bool) -> some View {
        Text("\(count)")
            .font(.system(size: 11, weight: .semibold).monospacedDigit())
            .frame(minWidth: 16, alignment: .center)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(
                highlighted
                    ? Color.accentColor.opacity(colorScheme == .dark ? 0.30 : 0.18)
                    : YTKTheme.inactivePillFill(for: colorScheme),
                in: Capsule()
            )
            .foregroundStyle(highlighted ? Color.accentColor : Color.secondary)
    }

    private var sidebarHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.90, green: 0.16, blue: 0.22),
                                Color(red: 0.56, green: 0.08, blue: 0.14),
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 30, height: 30)
                Image(systemName: "arrow.down.to.line.compact")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text("YTK")
                    .font(.system(size: 14, weight: .bold))
                Text(l10n.appSubtitle)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .padding(.bottom, 8)
    }

    private func appUpdateBanner(_ update: AppUpdateCheckResult) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "sparkles")
                .font(.system(size: 15))
                .foregroundStyle(.blue)
            Text(l10n.appUpdateAvailableBanner(latest: update.latestVersion, current: update.currentVersion))
                .font(.system(size: 13))
            Spacer()
            Button(l10n.openReleasePageButton) {
                state.openAppReleasePage()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            Button(l10n.later) {
                state.appUpdateBannerDismissed = true
            }
            .buttonStyle(.borderless)
            .controlSize(.small)
        }
        .padding(.horizontal, YTKTheme.pagePadding)
        .padding(.vertical, 10)
        .background(YTKTheme.infoBoxFill(for: colorScheme))
    }

    private func updateBanner(_ update: YtDlpUpdateCheckResult) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 15))
                .foregroundStyle(.blue)
            Text(l10n.updateAvailableBanner(latest: update.latestVersion, current: update.currentVersion))
                .font(.system(size: 13))
            Spacer()
            if state.isInstallingUpdate {
                ProgressView()
                    .controlSize(.small)
                Text(l10n.updatingLabel)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
            } else {
                Button(l10n.updateNow) {
                    Task { await state.installAvailableUpdate() }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                Button(l10n.later) {
                    state.updateBannerDismissed = true
                }
                .buttonStyle(.borderless)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, YTKTheme.pagePadding)
        .padding(.vertical, 10)
        .background(YTKTheme.infoBoxFill(for: colorScheme))
    }

    private func errorBanner(_ message: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 14))
                .foregroundStyle(.orange)
            Text(message)
                .font(.system(size: 13))
                .lineLimit(2)
                .help(message)
                .textSelection(.enabled)
            Spacer()
            Button {
                state.bannerError = nil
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
        .background(Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.10))
    }
}
