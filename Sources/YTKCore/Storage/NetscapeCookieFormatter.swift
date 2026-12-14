// Path: Sources/YTKCore/Storage/NetscapeCookieFormatter.swift
// Brief: Format, validate, and securely persist YouTube/Google session cookies in 0600 Netscape cookies.txt format.

import Darwin
import Foundation

public struct PortableCookie: Sendable, Equatable {
    public let domain: String
    public let path: String
    public let isSecure: Bool
    public let expiresDate: Date?
    public let name: String
    public let value: String

    public init(
        domain: String,
        path: String,
        isSecure: Bool,
        expiresDate: Date?,
        name: String,
        value: String
    ) {
        self.domain = domain
        self.path = path
        self.isSecure = isSecure
        self.expiresDate = expiresDate
        self.name = name
        self.value = value
    }

    public init(httpCookie: HTTPCookie) {
        self.domain = httpCookie.domain
        self.path = httpCookie.path
        self.isSecure = httpCookie.isSecure
        self.expiresDate = httpCookie.expiresDate
        self.name = httpCookie.name
        self.value = httpCookie.value
    }
}

public enum SessionCookieError: Error, Sendable, Equatable, LocalizedError {
    case notSignedIn
    case writeFailed(String)

    public var errorDescription: String? {
        switch self {
        case .notSignedIn:
            return "No active YouTube sign-in session found yet. Complete Google sign-in first, then click Save Session."
        case .writeFailed(let detail):
            return "Unable to securely save session cookies: \(detail)"
        }
    }
}

public enum NetscapeCookieFormatter {
    private static let authCookieNames: Set<String> = [
        "SID",
        "HSID",
        "SSID",
        "APISID",
        "SAPISID",
        "__Secure-1PSID",
        "__Secure-3PSID",
        "LOGIN_INFO",
    ]

    public static func isYouTubeHost(_ host: String) -> Bool {
        let lower = host.lowercased()
        return lower == "youtube.com"
            || lower.hasSuffix(".youtube.com")
            || lower == "youtu.be"
            || lower.hasSuffix(".youtu.be")
            || lower == "youtube-nocookie.com"
            || lower.hasSuffix(".youtube-nocookie.com")
    }

    public static func isRelevantDomain(_ domain: String) -> Bool {
        let lower = domain.lowercased()
        return lower == "youtube.com"
            || lower.hasSuffix(".youtube.com")
            || lower == "google.com"
            || lower.hasSuffix(".google.com")
            || lower == "youtu.be"
            || lower.hasSuffix(".youtu.be")
    }

    public static func hasAuthenticatedYouTubeSession(in cookies: [PortableCookie], now: Date = Date()) -> Bool {
        cookies.contains { cookie in
            let lowerDomain = cookie.domain.lowercased()
            let isYouTubeCookie = lowerDomain == "youtube.com" || lowerDomain.hasSuffix(".youtube.com")
            guard isYouTubeCookie,
                  authCookieNames.contains(cookie.name),
                  !cookie.value.isEmpty,
                  isSafeField(cookie.domain),
                  isSafeField(cookie.name),
                  isSafeField(cookie.value)
            else {
                return false
            }
            if let expires = cookie.expiresDate, expires <= now {
                return false
            }
            return true
        }
    }

    public static func format(_ cookies: [PortableCookie], now: Date = Date()) -> String {
        var lines: [String] = [
            "# Netscape HTTP Cookie File",
            "# Generated locally by YTK for authenticated yt-dlp sessions.",
            "",
        ]

        for cookie in cookies {
            guard isRelevantDomain(cookie.domain),
                  !cookie.name.isEmpty,
                  isSafeField(cookie.domain),
                  isSafeField(cookie.path),
                  isSafeField(cookie.name),
                  isSafeField(cookie.value)
            else {
                continue
            }
            if let expires = cookie.expiresDate, expires <= now {
                continue
            }

            let includeSubdomains = cookie.domain.hasPrefix(".") ? "TRUE" : "FALSE"
            let path = cookie.path.isEmpty ? "/" : cookie.path
            let secure = cookie.isSecure ? "TRUE" : "FALSE"
            let expires: String
            if let date = cookie.expiresDate {
                expires = String(max(0, Int(date.timeIntervalSince1970)))
            } else {
                // Session cookies use a far-future 32-bit epoch timestamp so yt-dlp keeps them valid.
                expires = "2147483647"
            }
            lines.append("\(cookie.domain)\t\(includeSubdomains)\t\(path)\t\(secure)\t\(expires)\t\(cookie.name)\t\(cookie.value)")
        }

        return lines.joined(separator: "\n") + "\n"
    }

    /// Create the cookie file with mode 0600 from birth via POSIX open() and atomically rename into place.
    public static func saveSession(cookies: [PortableCookie], to fileURL: URL, now: Date = Date()) throws {
        guard hasAuthenticatedYouTubeSession(in: cookies, now: now) else {
            throw SessionCookieError.notSignedIn
        }
        let parentDir = fileURL.deletingLastPathComponent()
        let fm = FileManager.default
        try fm.createDirectory(
            at: parentDir,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let tempURL = parentDir.appendingPathComponent(".session-cookies-\(UUID().uuidString).tmp")
        let fd = tempURL.path.withCString { cPath in
            Darwin.open(cPath, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW, mode_t(0o600))
        }
        guard fd >= 0 else {
            throw SessionCookieError.writeFailed("open() failed with errno \(errno)")
        }

        let content = format(cookies, now: now)
        let bytes = Array(content.utf8)
        var written = 0
        var writeErr: Int32 = 0

        bytes.withUnsafeBytes { rawBuffer in
            guard let base = rawBuffer.baseAddress else { return }
            while written < bytes.count {
                let n = Darwin.write(fd, base.advanced(by: written), bytes.count - written)
                if n > 0 {
                    written += n
                } else if n == -1 && errno == EINTR {
                    continue
                } else {
                    writeErr = errno
                    break
                }
            }
        }

        _ = Darwin.fsync(fd)
        Darwin.close(fd)

        guard writeErr == 0 else {
            _ = Darwin.unlink(tempURL.path)
            throw SessionCookieError.writeFailed("write() failed with errno \(writeErr)")
        }

        let renameStatus = tempURL.path.withCString { src in
            fileURL.path.withCString { dst in
                Darwin.rename(src, dst)
            }
        }
        guard renameStatus == 0 else {
            _ = Darwin.unlink(tempURL.path)
            throw SessionCookieError.writeFailed("rename() failed with errno \(errno)")
        }
    }

    public static func clearSession(at fileURL: URL) throws {
        let fm = FileManager.default
        if fm.fileExists(atPath: fileURL.path) {
            try fm.removeItem(at: fileURL)
        }
    }

    private static func isSafeField(_ value: String) -> Bool {
        !value.contains("\t") && !value.contains("\n") && !value.contains("\r")
    }
}
