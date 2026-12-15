// Path: Sources/YTKUI/Views/YouTubeSignInSheet.swift
// Brief: Isolated WKWebView sheet with live cookie observer, navigation controls, loading progress, and error recovery.

import AppKit
import SwiftUI
import WebKit
import YTKCore

public struct YouTubeSignInSheet: View {
    @Bindable var state: AppState
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var controller = SignInWebViewController()
    @State private var errorMessage: String?
    @State private var isSaving = false

    public init(state: AppState) {
        self.state = state
    }

    private var l10n: L10n { state.l10n }

    public var body: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(l10n.signInSheetTitle)
                            .font(.system(size: 15, weight: .semibold))
                        Text(l10n.signInSheetSubtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                    Spacer()

                    Button(l10n.cancel) {
                        dismiss()
                    }
                    .keyboardShortcut(.cancelAction)

                    if controller.sessionDetected {
                        Button {
                            saveSession()
                        } label: {
                            if isSaving {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Text(l10n.saveSessionButton)
                            }
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(isSaving)
                    } else {
                        Button {
                            saveSession()
                        } label: {
                            if isSaving {
                                ProgressView()
                                    .controlSize(.small)
                            } else {
                                Text(l10n.saveSessionButton)
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isSaving)
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        controller.goBack()
                    } label: {
                        Image(systemName: "chevron.backward")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(!controller.canGoBack)
                    .accessibilityLabel(l10n.backTooltip)
                    .help(l10n.backTooltip)

                    Button {
                        controller.reload()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 12, weight: .semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel(l10n.reloadTooltip)
                    .help(l10n.reloadTooltip)

                    Spacer()

                    if controller.sessionDetected {
                        Label(l10n.sessionReadyBadge, systemImage: "checkmark.circle.fill")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(YTKTheme.statusTint(for: .succeeded, scheme: colorScheme))
                    } else {
                        Label(l10n.signInWaitingBadge, systemImage: "person.crop.circle")
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)

            if controller.isLoading {
                ProgressView(value: max(controller.estimatedProgress, 0.08))
                    .progressViewStyle(.linear)
            }

            if let displayError = errorMessage ?? controller.navigationError {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(YTKTheme.statusTint(for: .partial, scheme: colorScheme))
                    Text(displayError)
                        .font(.system(size: 12))
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(Color.orange.opacity(colorScheme == .dark ? 0.18 : 0.11))
            }

            Divider()

            SignInWebViewRepresentable(controller: controller)
                .frame(minWidth: 540, minHeight: 540)
        }
        .frame(width: 620, height: 670)
        .preferredColorScheme(state.resolvedColorScheme)
    }

    private func saveSession() {
        isSaving = true
        errorMessage = nil
        Task { @MainActor in
            let cookies = await controller.readCookies()
            do {
                try state.saveYouTubeSession(cookies: cookies)
                isSaving = false
                dismiss()
                await state.testAuthentication()
            } catch SessionCookieError.notSignedIn {
                errorMessage = l10n.signInNotCompleteError
                isSaving = false
            } catch {
                errorMessage = error.localizedDescription
                isSaving = false
            }
        }
    }
}

@MainActor
@Observable
final class SignInWebViewController: NSObject, WKNavigationDelegate, WKUIDelegate, WKHTTPCookieStoreObserver {
    private static let safariUserAgent =
        "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    private static let loginURL =
        URL(string: "https://accounts.google.com/ServiceLogin?service=youtube&continue=https%3A%2F%2Fwww.youtube.com%2F")!

    var sessionDetected = false
    var isLoading = true
    var estimatedProgress: Double = 0
    var canGoBack = false
    var navigationError: String?

    let webView: WKWebView
    private var progressObservation: NSKeyValueObservation?
    private var loadingObservation: NSKeyValueObservation?
    private var backObservation: NSKeyValueObservation?

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.customUserAgent = Self.safariUserAgent
        self.webView = view
        super.init()

        view.navigationDelegate = self
        view.uiDelegate = self
        config.websiteDataStore.httpCookieStore.add(self)

        progressObservation = view.observe(\.estimatedProgress, options: [.new]) { [weak self] _, change in
            guard let value = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.estimatedProgress = value
            }
        }
        loadingObservation = view.observe(\.isLoading, options: [.new]) { [weak self] _, change in
            guard let loading = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.isLoading = loading
            }
        }
        backObservation = view.observe(\.canGoBack, options: [.new]) { [weak self] _, change in
            guard let back = change.newValue else { return }
            Task { @MainActor [weak self] in
                self?.canGoBack = back
            }
        }

        view.load(URLRequest(url: Self.loginURL))
    }

    func goBack() {
        webView.goBack()
    }

    func reload() {
        navigationError = nil
        if webView.url == nil {
            webView.load(URLRequest(url: Self.loginURL))
        } else {
            webView.reload()
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        navigationError = nil
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refreshSessionDetection()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled else { return }
        navigationError = error.localizedDescription
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        let nsError = error as NSError
        guard nsError.code != NSURLErrorCancelled else { return }
        navigationError = error.localizedDescription
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Handle target="_blank" OAuth/help links in-place instead of dropping clicks.
        if navigationAction.targetFrame == nil, let url = navigationAction.request.url {
            webView.load(URLRequest(url: url))
        }
        return nil
    }

    nonisolated func cookiesDidChange(in cookieStore: WKHTTPCookieStore) {
        Task { @MainActor [weak self] in
            self?.refreshSessionDetection()
        }
    }

    func readCookies() async -> [PortableCookie] {
        let store = webView.configuration.websiteDataStore.httpCookieStore
        return await withCheckedContinuation { continuation in
            store.getAllCookies { httpCookies in
                let mapped = httpCookies.map { PortableCookie(httpCookie: $0) }
                continuation.resume(returning: mapped)
            }
        }
    }

    private func refreshSessionDetection() {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let cookies = await self.readCookies()
            self.sessionDetected = NetscapeCookieFormatter.hasAuthenticatedYouTubeSession(in: cookies)
        }
    }
}

private struct SignInWebViewRepresentable: NSViewRepresentable {
    let controller: SignInWebViewController

    func makeNSView(context: Context) -> WKWebView {
        controller.webView
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
