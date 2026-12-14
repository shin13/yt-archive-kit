// Path: Sources/YTKApp/YTKApp.swift
// Brief: Thin macOS SwiftUI App entrypoint with safe quit confirmation and synchronous process-group shutdown.

import AppKit
import SwiftUI
import YTKCore
import YTKUI

@MainActor
final class YTKAppDelegate: NSObject, NSApplicationDelegate {
    weak var appState: AppState?

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let state = appState else {
            return .terminateNow
        }

        if state.hasActiveDownloads {
            let l10n = state.l10n
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = l10n.quitAlertTitle
            alert.informativeText = l10n.quitAlertBody(state.activeDownloadCount)
            // Keep non-destructive action as the default Return button.
            alert.addButton(withTitle: l10n.keepRunningButton)
            let quitButton = alert.addButton(withTitle: l10n.stopAndQuitButton)
            quitButton.hasDestructiveAction = true

            let response = alert.runModal()
            guard response == .alertSecondButtonReturn else {
                return .terminateCancel
            }
        }

        // Always terminate any active download, inspect, auth-test, or removed-item subprocess groups cleanly.
        state.cancelAllDownloads()
        DispatchQueue.global(qos: .userInitiated).async {
            state.terminateAllActiveProcessGroups(gracePeriodSeconds: 1.5)
            DispatchQueue.main.async {
                sender.reply(toApplicationShouldTerminate: true)
            }
        }
        return .terminateLater
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }
}

@main
struct YTKApp: App {
    @NSApplicationDelegateAdaptor(YTKAppDelegate.self) private var appDelegate
    @State private var state = AppState()

    var body: some Scene {
        WindowGroup("YTK") {
            MainWindowView(state: state)
                .onAppear {
                    appDelegate.appState = state
                }
        }
        .defaultSize(width: 920, height: 620)

        Settings {
            SettingsView(state: state)
        }
    }
}
