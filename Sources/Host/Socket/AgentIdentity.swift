// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core

/// Who is behind a client on the socket, from the client process and its parents. Identity is for
/// what the user sees and for Stop, not for access: any program running as the user may connect.
enum AgentIdentity {
    /// One process in the client's ancestry, as the host read it.
    struct Ancestor: Sendable, Equatable {
        let process: ProcessIdentity
        /// The executable's file name. For display only: Claude Code's is its version number.
        let executableName: String
        /// The program its verified code signature names, if it is one the host knows.
        let known: KnownAgent?
    }

    /// The agent for a client whose ancestry is `chain`, nearest first (the client itself, then its
    /// parent, up to but not including launchd).
    ///
    /// Stop binds to the nearest process signed as an agent, so whatever that agent runs in
    /// between (a script, `timeout`, a new shell) it stays bound. With no known agent, it binds to
    /// the nearest process that is not a shell, a command wrapper or `computer` itself: the program
    /// the user would call the agent. The name always describes that same process.
    ///
    /// A chain of only `computer` and shells was cut: it was started detached and its parent
    /// exited. It binds to its nearest process, and is named by `responsible`, the app macOS holds
    /// responsible for it, when that app's own signature names it.
    static func resolve(_ chain: [Ancestor], responsible: Ancestor? = nil) -> Agent? {
        if let bound = bound(chain) {
            return Agent(name: bound.known?.name ?? "Unknown program (\(bound.executableName))", process: bound.process)
        }
        guard let nearest = chain.first else { return nil }
        let name = responsible?.known?.name ?? "Unknown program (\(nearest.executableName))"
        return Agent(name: name, process: nearest.process)
    }

    /// Whether `resolve` names the chain from a verified signature in the chain itself.
    static func isVerified(_ chain: [Ancestor]) -> Bool { bound(chain)?.known != nil }

    /// Whether the chain holds nothing but `computer` and the shells that pass commands along: the
    /// program that started it is gone from it.
    static func isCut(_ chain: [Ancestor]) -> Bool { !chain.isEmpty && bound(chain) == nil }

    private static func bound(_ chain: [Ancestor]) -> Ancestor? {
        chain.first { $0.known?.kind == .agent } ?? chain.first { !passThrough.contains($0.executableName) }
    }

    /// Programs that only pass a command along, so the agent is further up. `login` sits between
    /// a terminal app and its shell.
    static let passThrough: Set<String> = [
        "computer", "sh", "bash", "zsh", "fish", "dash", "ksh", "tcsh", "csh", "nu", "login", "env", "timeout",
        "nohup", "xargs", "nice", "caffeinate",
    ]
}
