// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// What changed in an app between the agent's last output and its command, and who Front Desk saw
/// doing it. The output says it before the state, so the agent does not take the person's typing
/// or new messages for the result of its own command.
public struct ExternalChange: Sendable, Equatable {
    public let app: String
    public let actor: ChangeActor
    public let changes: ChangeCheck.Changes

    public init(app: String, actor: ChangeActor, changes: ChangeCheck.Changes) {
        self.app = app
        self.actor = actor
        self.changes = changes
    }

    /// One sentence, or nil when nothing changed.
    public var text: String? {
        guard !changes.isEmpty else { return nil }
        let app = ElementText.clean(self.app)
        switch actor {
        case .person(let typing):
            return "The user \(typing ? "typed in" : "used") \(app) after your last output. Before your command ran, "
                + "\(summary)."
        case .app:
            return "\(app) changed after your last output, before your command ran: \(summary)."
        }
    }

    /// "elements 41 and 44 changed, 3 elements appeared and 1 disappeared".
    private var summary: String {
        var parts: [String] = []
        if !changes.changed.isEmpty {
            let shown = changes.changed.prefix(Self.namedIDs).map { "\($0)" }
            let more = changes.changed.count - shown.count
            let named = (more > 0 ? shown + ["\(more) more"] : Array(shown)).spokenList
            parts.append("\(changes.changed.count == 1 ? "element" : "elements") \(named) changed")
        }
        if !changes.added.isEmpty {
            parts.append(changes.added.count == 1 ? "1 element appeared" : "\(changes.added.count) elements appeared")
        }
        if !changes.removed.isEmpty {
            parts.append("\(changes.removed.count) disappeared")
        }
        return parts.spokenList
    }

    /// IDs named before the rest are counted: the state below shows each of them anyway.
    private static let namedIDs = 5
}
