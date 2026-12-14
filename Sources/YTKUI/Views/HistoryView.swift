// Path: Sources/YTKUI/Views/HistoryView.swift
// Brief: Searchable local archive history view with status filters, Reveal in Finder, and re-queue actions.

import SwiftUI
import YTKCore

public enum HistoryFilter: String, CaseIterable, Identifiable {
    case all
    case succeeded
    case issues

    public var id: String { rawValue }
}

public struct HistoryView: View {
    @Bindable var state: AppState
    @State private var searchText = ""
    @State private var filter: HistoryFilter = .all
    @State private var showingClearAlert = false

    public init(state: AppState) {
        self.state = state
    }

    private var l10n: L10n { state.l10n }

    public var body: some View {
        VStack(spacing: 0) {
            filterHeader
            Divider()
            historyList
        }
        .onAppear {
            state.reloadHistory()
        }
        .alert(l10n.clearHistoryTitle, isPresented: $showingClearAlert) {
            Button(l10n.cancel, role: .cancel) {}
            Button(l10n.clearHistoryAction, role: .destructive) {
                state.clearHistory()
            }
        } message: {
            Text(l10n.clearHistoryMessage)
        }
    }

    private var filterHeader: some View {
        HStack(spacing: 12) {
            TextField(l10n.searchHistoryPlaceholder, text: $searchText)
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 13))
                .overlay(alignment: .trailing) {
                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .padding(.trailing, 7)
                        .accessibilityLabel(l10n.clearButton)
                    }
                }

            Picker("", selection: $filter) {
                Text(l10n.filterAll).tag(HistoryFilter.all)
                Text(l10n.filterCompleted).tag(HistoryFilter.succeeded)
                Text(l10n.filterIssues).tag(HistoryFilter.issues)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 220)

            Button {
                state.reloadHistory()
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 13, weight: .medium))
            }
            .accessibilityLabel(l10n.refreshHistoryTooltip)
            .help(l10n.refreshHistoryTooltip)

            Button(l10n.clearButton) {
                showingClearAlert = true
            }
            .disabled(state.history.isEmpty)
        }
        .padding(.horizontal, YTKTheme.pagePadding)
        .padding(.vertical, 16)
    }

    @ViewBuilder
    private var historyList: some View {
        if filteredRecords.isEmpty {
            VStack(spacing: 12) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 38, weight: .light))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(.tertiary)
                Text(state.history.isEmpty ? l10n.emptyHistoryTitle : l10n.emptyHistoryFiltered)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                if !state.history.isEmpty && (!searchText.isEmpty || filter != .all) {
                    Button(l10n.resetFilterButton) {
                        searchText = ""
                        filter = .all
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
                    ForEach(filteredRecords) { record in
                        HistoryRecordRow(record: record, state: state)
                    }
                }
                .padding(YTKTheme.pagePadding)
            }
        }
    }

    private var filteredRecords: [HistoryRecord] {
        state.history.filter { record in
            switch filter {
            case .all:
                break
            case .succeeded:
                if record.status != .succeeded && record.status != .skipped { return false }
            case .issues:
                if record.status == .succeeded || record.status == .skipped { return false }
            }

            let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard !query.isEmpty else { return true }
            return record.title.lowercased().contains(query)
                || record.channel.lowercased().contains(query)
                || record.url.lowercased().contains(query)
        }
    }
}

private struct HistoryRecordRow: View {
    let record: HistoryRecord
    let state: AppState
    @Environment(\.colorScheme) private var colorScheme

    private var l10n: L10n { state.l10n }
    private var statusColor: Color { YTKTheme.statusTint(for: record.status, scheme: colorScheme) }

    private var existingPath: String? {
        state.existingPath(for: record)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: YTKTheme.statusSymbol(for: record.status))
                .font(.system(size: 16, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(statusColor)
                .frame(width: 22)

            VStack(alignment: .leading, spacing: 4) {
                Text(record.title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .lineLimit(1)

                HStack(spacing: 8) {
                    Text(record.channel)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)

                    Text(record.preset.shortLabel)
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(YTKTheme.inactivePillFill(for: colorScheme), in: Capsule())
                        .fixedSize()

                    Text(l10n.statusLabel(record.status))
                        .font(.system(size: 11.5, weight: .medium))
                        .foregroundStyle(statusColor)
                        .fixedSize()

                    Text(
                        record.recordedAt.formatted(
                            Date.FormatStyle(date: .abbreviated, time: .shortened).locale(l10n.locale)
                        )
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .fixedSize()
                }

                if let message = record.message, !message.isEmpty, record.status != .succeeded {
                    Text(message)
                        .font(.system(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .help(message)
                        .textSelection(.enabled)
                }
            }

            Spacer(minLength: 10)

            if let path = existingPath {
                Button {
                    state.revealInFinder(path: path)
                } label: {
                    Label(l10n.revealButton, systemImage: "folder")
                        .font(.system(size: 12))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else if !record.outputPaths.isEmpty {
                Text(l10n.fileMissingHint)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.tertiary)
            }

            Button {
                state.requeueFromHistory(record)
            } label: {
                Image(systemName: "plus.circle")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 26, height: 26)
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .accessibilityLabel(l10n.requeueTooltip)
            .help(l10n.requeueTooltip)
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
}
