// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation

/// Web origins and browser-internal schemes that agents are kept out of by default, extending
/// `ProtectedApps` cleanly into browser tabs.
public struct ProtectedDomains: Sendable, Equatable {
    public struct Match: Sendable, Equatable {
        public let name: String
        public let reason: String
    }

    public let extraDomains: Set<String>

    public init(extraDomains: Set<String> = []) {
        self.extraDomains = Set(extraDomains.map { $0.lowercased() })
    }

    /// Schemes that always belong to the browser itself rather than user webpages.
    private static let internalSchemes: Set<String> = [
        "chrome",
        "chrome-extension",
        "chrome-search",
        "devtools",
        "edge",
        "brave",
        "vivaldi",
        "arc",
        "file",
    ]

    /// Password-manager and credential-vault domains kept out by default, matching `ProtectedApps`.
    private static let defaultDomains: [(suffix: String, name: String)] = [
        ("1password.com", "1Password"),
        ("bitwarden.com", "Bitwarden"),
        ("dashlane.com", "Dashlane"),
        ("lastpass.com", "LastPass"),
        ("nordpass.com", "NordPass"),
        ("pass.proton.me", "Proton Pass"),
        ("icloud.com/passwords", "iCloud Passwords"),
    ]

    /// Returns a protection match if `urlString` points at a protected scheme or domain.
    public func match(urlString: String) -> Match? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let url = URL(string: trimmed), let scheme = url.scheme?.lowercased() else {
            return nil
        }
        if Self.internalSchemes.contains(scheme) {
            return Match(
                name: "\(scheme)://",
                reason: "Browser internal pages (\(scheme)://) are kept out of agent control.")
        }
        guard let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        let hostAndPath = "\(host)\(url.path().lowercased())"
        for entry in Self.defaultDomains {
            if entry.suffix.contains("/") {
                if hostAndPath.hasPrefix(entry.suffix) {
                    return Match(
                        name: entry.name,
                        reason: "\(entry.name) is kept out of agent control.")
                }
            } else if host == entry.suffix || host.hasSuffix(".\(entry.suffix)") {
                return Match(
                    name: entry.name,
                    reason: "\(entry.name) is kept out of agent control.")
            }
        }
        for custom in extraDomains {
            if host == custom || host.hasSuffix(".\(custom)") {
                return Match(
                    name: custom,
                    reason: "\(custom) is kept out of agent control.")
            }
        }
        return nil
    }
}
