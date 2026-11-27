// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Security

/// Programs the host names by their code signature. An agent's name on the menu and in Recently
/// comes only from here, checked against the running process's signature, never from an
/// environment variable, which any program can set. Each entry was read from a real install with
/// `codesign -dvv`; a program missing here shows as "Unknown program (<executable>)".
struct KnownAgent: Sendable, Equatable {
    let name: String
    /// The Developer ID team, or nil for software Apple signs itself.
    let team: String?
    /// The signing identifier. Helper processes of an app (Electron's, say) match too, because
    /// they are signed as `<identifier>.<helper>`.
    let identifier: String
    let kind: Kind

    enum Kind: Sendable, Equatable {
        /// The agent itself: Stop binds to its process, so it stays stopped whatever it runs next.
        case agent
        /// An app that runs shells (a terminal, an agent's desktop app). It names a caller with no
        /// agent of its own, such as the user typing `computer` by hand.
        case app
    }

    /// Whether a process signed with `identifier` by `team` is this program or one of its helpers.
    func matches(team: String?, identifier: String) -> Bool {
        team == self.team && (identifier == self.identifier || identifier.hasPrefix(self.identifier + "."))
    }

    /// The code requirement a matching process must satisfy, checked against the running code, so
    /// a binary that only copies the identifier is not taken for the real one.
    func requirement(forIdentifier identifier: String) -> String {
        guard let team else { return "anchor apple and identifier \"\(identifier)\"" }
        return "anchor apple generic and identifier \"\(identifier)\" and certificate leaf[subject.OU] = \"\(team)\""
    }

    static let all: [KnownAgent] = [
        KnownAgent(name: "Claude Code", team: "Q6L2SF6YDW", identifier: "com.anthropic.claude-code", kind: .agent),
        // The Codex CLI is signed "codex" wherever it is installed: npm, T3 Code's copy, and the
        // one inside the Codex app.
        KnownAgent(name: "Codex", team: "2DC432GLL2", identifier: "codex", kind: .agent),
        KnownAgent(name: "Antigravity", team: "EQHXZ8M8AV", identifier: "cli", kind: .agent),
        KnownAgent(name: "Claude", team: "Q6L2SF6YDW", identifier: "com.anthropic.claudefordesktop", kind: .app),
        KnownAgent(name: "Codex", team: "2DC432GLL2", identifier: "com.openai.codex", kind: .app),
        KnownAgent(name: "Antigravity", team: "EQHXZ8M8AV", identifier: "com.google.antigravity", kind: .app),
        KnownAgent(name: "T3 Code", team: "ARK85ZXQ4Z", identifier: "com.t3tools.t3code", kind: .app),
        KnownAgent(name: "Cursor", team: "VDXQ22DGB9", identifier: "com.todesktop.230313mzl4w4u92", kind: .app),
        KnownAgent(name: "Ghostty", team: "24VZTF6M5V", identifier: "com.mitchellh.ghostty", kind: .app),
        KnownAgent(name: "Terminal", team: nil, identifier: "com.apple.Terminal", kind: .app),
    ]

    /// Setup's practice agent: the Practice app inside this one, signed by the same team as
    /// `<this app's bundle ID>.practice`. Nil for a build signed without a team.
    static let practice: KnownAgent? = {
        guard let bundleID = Bundle.main.bundleIdentifier, let team = ownTeam() else { return nil }
        return KnownAgent(name: "Practice", team: team, identifier: bundleID + ".practice", kind: .agent)
    }()

    static func matching(team: String?, identifier: String) -> KnownAgent? {
        (all + [practice].compactMap { $0 }).first { $0.matches(team: team, identifier: identifier) }
    }

    /// The team that signed the running host.
    private static func ownTeam() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var details: CFDictionary?
        guard
            SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &details)
                == errSecSuccess
        else { return nil }
        return (details as NSDictionary?)?[kSecCodeInfoTeamIdentifier] as? String
    }
}
