// Path: Sources/YTKUI/Theme/YTKTheme.swift
// Brief: Adaptive Light/Dark/System theme tokens, spacing constants, and NSApp appearance synchronization.

import AppKit
import SwiftUI
import YTKCore

public enum YTKTheme {
    // Consistent macOS layout spacing
    public static let pagePadding: CGFloat = 20
    public static let cardPadding: CGFloat = 14
    public static let cardRadius: CGFloat = 12
    public static let rowSpacing: CGFloat = 12

    /// Read macOS's real system appearance directly from Global Domain regardless of any active NSApp override.
    public static func currentSystemColorScheme() -> ColorScheme {
        let style = UserDefaults.standard.string(forKey: "AppleInterfaceStyle")
        return style?.caseInsensitiveCompare("Dark") == .orderedSame ? .dark : .light
    }

    public static func resolvedColorScheme(for mode: AppearanceMode, systemScheme: ColorScheme) -> ColorScheme {
        switch mode {
        case .system: return systemScheme
        case .light: return .light
        case .dark: return .dark
        }
    }

    @MainActor
    public static func applyAppAppearance(_ mode: AppearanceMode) {
        let target: NSAppearance?
        switch mode {
        case .system:
            target = nil
        case .light:
            target = NSAppearance(named: .aqua)
        case .dark:
            target = NSAppearance(named: .darkAqua)
        }
        NSApp.appearance = target
        // Propagate immediately to every open window (Main, Settings, Sheets) to avoid delayed partial redraws.
        for window in NSApp.windows {
            window.appearance = target
            window.invalidateShadow()
            window.viewsNeedDisplay = true
        }
    }

    public static func cardBackground(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.055)
            : Color(nsColor: .controlBackgroundColor)
    }

    public static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.11)
            : Color.black.opacity(0.08)
    }

    public static func subtleSurface(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.04)
            : Color.black.opacity(0.03)
    }

    public static func inactivePillFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.white.opacity(0.10)
            : Color.black.opacity(0.06)
    }

    public static func infoBoxFill(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.blue.opacity(0.14)
            : Color.blue.opacity(0.07)
    }

    public static func infoBoxBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.blue.opacity(0.28)
            : Color.blue.opacity(0.18)
    }

    public static func statusTint(for status: ArchiveStatus, scheme: ColorScheme) -> Color {
        switch status {
        case .queued:
            return .secondary
        case .inspecting, .downloading:
            return scheme == .dark ? Color(red: 0.38, green: 0.68, blue: 1.0) : Color(red: 0.08, green: 0.45, blue: 0.88)
        case .succeeded:
            return scheme == .dark ? Color(red: 0.30, green: 0.84, blue: 0.45) : Color(red: 0.13, green: 0.58, blue: 0.25)
        case .skipped, .partial:
            return scheme == .dark ? Color(red: 1.0, green: 0.68, blue: 0.25) : Color(red: 0.82, green: 0.44, blue: 0.04)
        case .cancelled, .timedOut, .failed, .inspectionFailed:
            return scheme == .dark ? Color(red: 1.0, green: 0.42, blue: 0.42) : Color(red: 0.82, green: 0.16, blue: 0.18)
        }
    }

    public static func statusSymbol(for status: ArchiveStatus) -> String {
        switch status {
        case .queued: return "circle.dotted"
        case .inspecting: return "magnifyingglass.circle"
        case .downloading: return "arrow.down.circle.fill"
        case .succeeded: return "checkmark.circle.fill"
        case .skipped: return "arrow.uturn.right.circle.fill"
        case .partial: return "exclamationmark.circle.fill"
        case .cancelled: return "xmark.circle.fill"
        case .timedOut: return "clock.badge.exclamationmark.fill"
        case .failed, .inspectionFailed: return "exclamationmark.triangle.fill"
        }
    }
}
