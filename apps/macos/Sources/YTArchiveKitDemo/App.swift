// Path: apps/macos/Sources/YTArchiveKitDemo/App.swift
// Brief: Provide the SwiftUI archive queue and core-backed preview UI.

import AppKit
import SwiftUI

@main
struct YTArchiveKitDemoApp: App {
    var body: some Scene {
        WindowGroup("YT Archive Kit") {
            ContentView()
                .frame(minWidth: 680, idealWidth: 680, minHeight: 460)
        }
        .windowResizability(.contentSize)
    }
}

struct QueueItem: Identifiable {
    let id: UUID
    let url: String
    var title: String
    var channel: String
    var playlist: String?
    var presets: Set<Preset>
    var variantIDs: [Preset: UUID]
    var status: ItemStatus = .queued
    var errorMessage: String?

    func destination(root: String) -> String {
        let base = "\(root)/\(channel)"
        if let playlist {
            return "\(base)/\(playlist)/\(title)"
        }
        return "\(base)/\(title)"
    }
}

enum ItemStatus: String {
    case queued = "Queued"
    case inspecting = "Inspecting…"
    case archiving = "Archiving…"
    case completed = "Completed"
    case skipped = "Skipped"
    case partial = "Partially completed"
    case cancelled = "Cancelled"
    case timedOut = "Timed out"
    case failed = "Inspection failed"
    case archiveFailed = "Archive failed"

    var icon: String {
        switch self {
        case .queued: return "circle"
        case .inspecting: return "arrow.triangle.2.circlepath"
        case .archiving: return "arrow.down.circle"
        case .completed: return "checkmark.circle.fill"
        case .skipped: return "arrow.right.circle"
        case .partial: return "exclamationmark.circle"
        case .cancelled: return "xmark.circle"
        case .timedOut: return "clock.badge.exclamationmark"
        case .failed, .archiveFailed: return "exclamationmark.triangle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .queued: return .secondary
        case .inspecting: return .blue
        case .archiving: return .orange
        case .completed: return .green
        case .skipped: return .orange
        case .partial: return .orange
        case .cancelled, .timedOut: return .red
        case .failed, .archiveFailed: return .red
        }
    }
}

enum Preset: String, CaseIterable, Identifiable, Hashable {
    case audio = "Audio MP3"
    case video = "Video 720p"

    var id: String { rawValue }

    var shortName: String {
        switch self {
        case .audio: return "Audio"
        case .video: return "Video"
        }
    }

    var defaultOutputRoot: String {
        switch self {
        case .audio: return "~/Music/ytak"
        case .video: return "~/Movies/ytak"
        }
    }
}

enum Appearance: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"

    var id: String { rawValue }

    var icon: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }

    var next: Appearance {
        switch self {
        case .system: return .light
        case .light: return .dark
        case .dark: return .system
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light: return .light
        case .dark: return .dark
        }
    }
}

struct ContentView: View {
    @State private var urlText = ""
    @State private var queue: [QueueItem] = []
    @State private var videoRoot = Preset.video.defaultOutputRoot
    @State private var audioRoot = Preset.audio.defaultOutputRoot
    @State private var appearance: Appearance = .system
    @State private var showingPreview = false
    @State private var preflightPayload: PreflightPayload?
    @State private var previewPayload: PreviewPayload?
    @State private var previewError: String?
    @State private var previewLoading = false
    @State private var showingReplaceConfirmation = false
    @State private var archivePlansPendingConfirmation: [PreviewPlanRequest] = []
    @State private var showingAbout = false
    @FocusState private var isURLFieldFocused: Bool
    private let archiveClient = BridgeArchiveClient()

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        addURLSection
                            .id("top")
                        queueSection
                        actionSection
                    }
                    .padding(24)
                }
                .onAppear {
                    proxy.scrollTo("top", anchor: .top)
                }
            }
        }
        .preferredColorScheme(appearance.colorScheme)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear {
            isURLFieldFocused = true
            resizeWindowForLaunch()
        }
        .sheet(isPresented: $showingPreview) {
            PreviewView(
                queue: queue,
                videoRoot: videoRoot,
                audioRoot: audioRoot,
                preflight: preflightPayload,
                payload: previewPayload,
                isLoading: previewLoading,
                errorMessage: previewError
            )
        }
        .sheet(isPresented: $showingAbout) {
            AboutView()
        }
        .alert("Already archived", isPresented: $showingReplaceConfirmation) {
            Button("Cancel", role: .cancel) {
                archivePlansPendingConfirmation = []
            }
            Button("Replace", role: .destructive) {
                confirmArchiveReplacement()
            }
        } message: {
            Text("One or more selected outputs already exist in your archive history. Replace them?")
        }
    }

    private var header: some View {
        HStack {
            Image(systemName: "shippingbox.fill")
                .font(.title2)
                .foregroundStyle(Color(red: 1, green: 0.05, blue: 0.05))
            Text("YT Archive Kit")
                .font(.title2.weight(.semibold))
            Spacer()
            Button {
                appearance = appearance.next
            } label: {
                Image(systemName: appearance.icon)
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .focusable(false)
            .help("Appearance: \(appearance.rawValue). Click to switch.")
            Button("About") {
                showingAbout = true
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 16)
    }

    private var addURLSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Add a video or playlist")
                .font(.headline)
            HStack(spacing: 8) {
                TextField("Paste a YouTube URL", text: $urlText)
                    .textFieldStyle(.roundedBorder)
                    .focused($isURLFieldFocused)
                    .onSubmit { addURL() }
                    .overlay(alignment: .trailing) {
                        if !urlText.isEmpty {
                            Button {
                                urlText = ""
                                isURLFieldFocused = true
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .padding(.trailing, 8)
                            .help("Clear URL")
                        }
                    }
                Button("Paste") {
                    urlText = NSPasteboard.general.string(forType: .string) ?? ""
                }
                Button("Add", action: addURL)
                    .keyboardShortcut(.defaultAction)
                    .disabled(urlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            Text("Paste reads the current clipboard. Add inspects metadata before queuing the item.")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private func resizeWindowForLaunch() {
        DispatchQueue.main.async {
            guard let window = NSApp.windows.first(where: { $0.title == "YT Archive Kit" }) else { return }
            window.setContentSize(NSSize(width: 680, height: 460))
        }
    }

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Queue")
                    .font(.headline)
                Spacer()
                if !queue.isEmpty {
                    Text("\(queue.count) item(s)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Button("Clear") {
                        queue.removeAll()
                    }
                    .buttonStyle(.borderless)
                }
            }

            if queue.isEmpty {
                Color.clear
                    .frame(maxWidth: .infinity)
                    .frame(height: 90)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach($queue) { $item in
                            HStack(spacing: 10) {
                                Image(systemName: $item.wrappedValue.status.icon)
                                    .foregroundStyle($item.wrappedValue.status.tint)
                                    .frame(width: 20)
                                Text($item.wrappedValue.title)
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                    .frame(width: 180, alignment: .leading)
                                Text($item.wrappedValue.channel)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .frame(width: 100, alignment: .leading)
                                HStack(spacing: 4) {
                                    ForEach(Preset.allCases) { preset in
                                        Button {
                                            if $item.wrappedValue.presets.contains(preset), $item.wrappedValue.presets.count > 1 {
                                                $item.wrappedValue.presets.remove(preset)
                                            } else {
                                                $item.wrappedValue.presets.insert(preset)
                                                if $item.wrappedValue.variantIDs[preset] == nil {
                                                    $item.wrappedValue.variantIDs[preset] = UUID()
                                                }
                                            }
                                        } label: {
                                            Label(preset.shortName, systemImage: $item.wrappedValue.presets.contains(preset) ? "checkmark.square.fill" : "square")
                                                .font(.caption)
                                        }
                                        .buttonStyle(.plain)
                                        .help(preset.rawValue)
                                    }
                                }
                                .frame(width: 125, alignment: .leading)
                                Spacer(minLength: 4)
                                Text($item.wrappedValue.status.rawValue)
                                    .font(.caption)
                                    .foregroundStyle($item.wrappedValue.status.tint)
                                    .lineLimit(1)
                                Button(role: .destructive) {
                                    queue.removeAll { $0.id == $item.wrappedValue.id }
                                } label: {
                                    Image(systemName: "trash")
                                }
                                .buttonStyle(.borderless)
                                .help("Remove this item")
                            }
                            .padding(10)
                            if $item.wrappedValue.id != queue.last?.id {
                                Divider()
                            }
                        }
                    }
                }
                .frame(height: 90)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
            }
        }
    }

    private var actionSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Archive settings")
                .font(.headline)
            storageRow(for: .video, path: videoRoot)
            storageRow(for: .audio, path: audioRoot)
            HStack {
                Spacer()
                Button("Preview", action: loadPreview)
                    .disabled(queue.isEmpty || !queue.contains(where: { $0.status == .queued }))
                Button("Archive", action: beginArchive)
                    .buttonStyle(.borderedProminent)
                    .disabled(queue.isEmpty || queue.contains(where: { $0.status == .archiving || $0.status == .inspecting || $0.status == .failed }))
            }
            .padding(.top, 8)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
    }

    private func storageRow(for preset: Preset, path: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: preset == .video ? "film" : "music.note")
                .foregroundStyle(.secondary)
            Text(preset.rawValue)
                .font(.caption)
                .frame(width: 82, alignment: .leading)
            Text(path)
                .font(.callout)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Button("Choose…") {
                chooseOutputFolder(for: preset)
            }
            Button("Open") {
                openOutputFolder(path: path)
            }
        }
    }

    private func addURL() {
        let trimmed = urlText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let itemID = UUID()
        queue.append(
            QueueItem(
                id: itemID,
                url: trimmed,
                title: "Inspecting…",
                channel: "Resolving metadata…",
                playlist: nil,
                presets: [.video],
                variantIDs: [.video: UUID()],
                status: .inspecting
            )
        )
        urlText = ""
        Task { @MainActor in
            do {
                let metadata = try await archiveClient.inspect(url: trimmed)
                guard let index = queue.firstIndex(where: { $0.id == itemID }) else { return }
                queue[index].title = metadata.title
                queue[index].channel = metadata.channel
                queue[index].playlist = metadata.playlist
                queue[index].status = .queued
                queue[index].errorMessage = nil
            } catch {
                guard let index = queue.firstIndex(where: { $0.id == itemID }) else { return }
                queue[index].title = "Inspection failed"
                queue[index].channel = error.localizedDescription
                queue[index].status = .failed
                queue[index].errorMessage = error.localizedDescription
            }
        }
    }

    private func previewPlans() -> [PreviewPlanRequest] {
        queue.compactMap { item in
            guard item.status == .queued else { return nil }
            let variants = item.presets.sorted { $0.rawValue < $1.rawValue }.map { preset in
                PreviewVariantRequest(
                    variantID: item.variantIDs[preset] ?? UUID(),
                    mode: preset == .video ? "video" : "audio",
                    preset: preset == .video ? "video_720p" : "audio_mp3"
                )
            }
            return PreviewPlanRequest(itemID: item.id, url: item.url, variants: variants)
        }
    }

    private func loadPreview() {
        let plans = previewPlans()
        guard !plans.isEmpty else { return }
        previewPayload = nil
        preflightPayload = nil
        previewError = nil
        previewLoading = true
        showingPreview = true
        Task { @MainActor in
            do {
                preflightPayload = try await archiveClient.preflight(plans: plans, replace: false)
                previewPayload = try await archiveClient.preview(plans: plans)
            } catch {
                previewError = error.localizedDescription
            }
            previewLoading = false
        }
    }

    private func beginArchive() {
        let plans = previewPlans()
        guard !plans.isEmpty else { return }
        Task { @MainActor in
            do {
                let preflight = try await archiveClient.preflight(plans: plans, replace: false)
                let hasSkippedVariant = preflight.plans.contains { plan in
                    plan.decisions.contains { $0.disposition == "skip" }
                }
                if hasSkippedVariant {
                    archivePlansPendingConfirmation = plans
                    showingReplaceConfirmation = true
                } else {
                    runArchive(plans: plans, replace: false)
                }
            } catch {
                previewError = error.localizedDescription
            }
        }
    }

    private func confirmArchiveReplacement() {
        let plans = archivePlansPendingConfirmation
        archivePlansPendingConfirmation = []
        guard !plans.isEmpty else { return }
        Task { @MainActor in
            do {
                let preflight = try await archiveClient.preflight(plans: plans, replace: true)
                let hasBlockedVariant = preflight.plans.contains { plan in
                    plan.decisions.contains { $0.disposition != "ready" }
                }
                guard !hasBlockedVariant else {
                    previewError = "Archive was not approved for every selected output."
                    return
                }
                runArchive(plans: plans, replace: true)
            } catch {
                previewError = error.localizedDescription
            }
        }
    }

    private func chooseOutputFolder(for preset: Preset) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            if preset == .video {
                videoRoot = url.path
            } else {
                audioRoot = url.path
            }
        }
    }

    private func openOutputFolder(path: String) {
        let expandedPath = NSString(string: path).expandingTildeInPath
        let folderURL = URL(fileURLWithPath: expandedPath, isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: folderURL, withIntermediateDirectories: true)
            NSWorkspace.shared.open(folderURL)
        } catch {
            NSSound.beep()
        }
    }

    private func runArchive(plans: [PreviewPlanRequest], replace: Bool) {
        for index in queue.indices where plans.contains(where: { $0.itemID == queue[index].id }) {
            queue[index].status = .archiving
            queue[index].errorMessage = nil
        }
        Task { @MainActor in
            do {
                let payload = try await archiveClient.archive(
                    plans: plans,
                    replace: replace,
                    outputRoots: ["video": videoRoot, "audio": audioRoot]
                )
                for parent in payload.parents {
                    guard let index = queue.firstIndex(where: { $0.id == parent.itemID }) else { continue }
                    queue[index].status = itemStatus(for: parent.status)
                    queue[index].errorMessage = payload.items
                        .filter { $0.itemID == parent.itemID && $0.message != nil }
                        .compactMap(\.message)
                        .joined(separator: " ")
                    if queue[index].errorMessage?.isEmpty == true {
                        queue[index].errorMessage = nil
                    }
                }
            } catch {
                for index in queue.indices where plans.contains(where: { $0.itemID == queue[index].id }) {
                    queue[index].status = .archiveFailed
                    queue[index].errorMessage = error.localizedDescription
                }
            }
        }
    }

    private func itemStatus(for status: String) -> ItemStatus {
        switch status {
        case "succeeded": return .completed
        case "skipped": return .skipped
        case "partial": return .partial
        case "cancelled": return .cancelled
        case "timed_out": return .timedOut
        case "failed": return .archiveFailed
        default: return .archiveFailed
        }
    }
}

struct PreviewView: View {
    let queue: [QueueItem]
    let videoRoot: String
    let audioRoot: String
    let preflight: PreflightPayload?
    let payload: PreviewPayload?
    let isLoading: Bool
    let errorMessage: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Preview")
                    .font(.title2.weight(.semibold))
                Spacer()
                Button("Close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("Nothing will be downloaded. This is the plan the core would execute.")
                        .foregroundStyle(.secondary)
                    if isLoading {
                        ProgressView("Loading core preview…")
                    } else if let errorMessage {
                        Label(errorMessage, systemImage: "exclamationmark.triangle")
                            .foregroundStyle(.red)
                    } else if let payload {
                        LabeledContent("Items", value: "\(payload.parents.count)")
                        Divider()
                        ForEach(Array(payload.items.enumerated()), id: \.offset) { _, item in
                            let queueItem = queue.first { $0.id == item.itemID }
                            VStack(alignment: .leading, spacing: 2) {
                                Label(queueItem?.title ?? item.url, systemImage: "link")
                                Text("\(item.preset) · \(item.status)")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                if let decision = preflight?.plans
                                    .first(where: { $0.itemID == item.itemID })?.decisions
                                    .first(where: { $0.variantID == item.variantID }) {
                                    Text("Preflight: \(decision.disposition)\(decision.message.map { " · \($0)" } ?? "")")
                                        .font(.caption)
                                        .foregroundStyle(decision.disposition == "skip" ? .orange : .secondary)
                                }
                                Text(queueItem?.channel ?? item.url)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if let queueItem {
                                    Text("→ \(queueItem.destination(root: item.mode == "video" ? videoRoot : audioRoot))")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                if let message = item.message {
                                    Text(message)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(24)
        .frame(width: 500, height: 360)
    }
}

struct AboutView: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "shippingbox.fill")
                .font(.system(size: 42))
                .foregroundStyle(Color(red: 1, green: 0.05, blue: 0.05))
            Text("YT Archive Kit")
                .font(.title2.weight(.semibold))
            Text("A simple local-first archive tool.\nArchive execution remains in prototype mode.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Close") { dismiss() }
                .keyboardShortcut(.cancelAction)
        }
        .padding(28)
        .frame(width: 360, height: 240)
    }
}
