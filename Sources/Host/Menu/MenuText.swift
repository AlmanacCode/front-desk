// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// The menu's words, in one place, as plain functions of what it shows.
enum MenuText {
    /// The first line of the menu: what needs the user, else who is working.
    static func header(working: [WorkingSession], switchesOff: [Permission]) -> String {
        if switchesOff.contains(.accessibility) { return "Agents can't use your apps" }
        if switchesOff.contains(.screenRecording) { return "Agents can't see the apps they work in" }
        switch working.count {
        case 0: return "No agents working"
        case 1: return row(working[0])
        default: return "\(working.count) agents working"
        }
    }

    /// Shown while Front Desk could not give the person's keyboard back to the app in front.
    static let keyboardElsewhere = "Your typing may be going to a hidden window. Click your own window."

    /// "Claude 1 is using Mail", or "Codex 1 is waiting for you in Slack" while you use it.
    static func row(_ session: WorkingSession) -> String {
        if let app = session.waitingIn { return "\(session.nameTag) is waiting for you in \(app)" }
        return "\(session.nameTag) is using \(session.apps.spokenList)"
    }

    /// One ask in Needs you: "Codex 1 needs you to sign in to Google Chrome · asked 3 min ago".
    static func ask(_ ask: Ask, now: ContinuousClock.Instant = .now) -> String {
        if ask.isPersonsTurn {
            return "Your turn: \(ask.summary.replacingOccurrences(of: " needs you", with: " asked you"))"
        }
        let minutes = Int((now - ask.openedAt).components.seconds / 60)
        return ask.summary + (minutes < 1 ? "" : " · asked \(minutes) min ago")
    }

    /// One line of Recently: "Claude 1 · Mail · 14 actions · now", or what stopped it.
    static func recent(_ row: HostModel.RecentRow, now: Date) -> String {
        let summary: String
        if row.steps.contains(.stoppedByUser) {
            summary = "stopped by you"
        } else if row.steps.contains(.cutOff) {
            summary = "cut off, may have run"
        } else if row.steps.contains(.keptOut) {
            summary = "kept out"
        } else if row.actions > 0 {
            summary = row.actions == 1 ? "1 action" : "\(row.actions) actions"
        } else {
            summary = row.steps.contains(.screenshot) ? "looked" : "read"
        }
        let parts = [row.nameTag] + (row.app.map { [$0] } ?? []) + [summary, ago(row.latest, now: now)]
        return parts.joined(separator: " · ")
    }

    /// One step in plain words: "Clicked “Reply”", "Typed “Thanks, on it!”", "Read Slack".
    static func step(_ step: RecentStep, app: String?) -> String {
        let app = app ?? "the app"
        switch step {
        case .read: return "Read \(app)"
        case .screenshot: return "Took a screenshot of \(app)"
        case .clicked(let label, let button, let count):
            let verb = count >= 2 ? "Double-clicked" : button == .right ? "Right-clicked" : "Clicked"
            return label.map { "\(verb) \(quoted($0))" } ?? "\(verb) a point in the window"
        case .typed(let text): return "Typed \(quoted(text))"
        case .pasted(let text): return "Pasted \(quoted(text))"
        case .pressed(let keys): return "Pressed \(keys)"
        case .set(let label, let value):
            return "Set \(label.map(quoted) ?? "a field") to \(quoted(value))"
        case .scrolled(let direction): return "Scrolled \(direction.rawValue)"
        case .dragged: return "Dragged in the window"
        case .selected(let text): return "Selected \(quoted(text))"
        case .chose(let action, let label):
            return label.map { "Chose \(quoted(action)) on \(quoted($0))" } ?? "Chose \(quoted(action))"
        case .menu(let path): return "Chose \(path.joined(separator: " > ")) from the menu"
        case .waited: return "Waited for you"
        case .keptOut: return "Kept out of \(app)"
        case .stoppedByUser: return "Stopped by you"
        case .cutOff: return "Cut off, may have run"
        case .mayNotHaveRun: return "May not have finished"
        case .keyboardReturned: return "Gave your keyboard back"
        case .personDid(let reason):
            return reason == .signIn ? "You signed in to \(app)" : "You did a step in \(app)"
        case .clipboardChanged: return "Changed your clipboard"
        }
    }

    /// “Thanks, on it!”, cut to `Limits.recentText` characters, on one line.
    static func quoted(_ text: String) -> String {
        let line = text.replacingOccurrences(of: "\n", with: " ")
        let short = line.count > Limits.recentText ? line.prefix(Limits.recentText - 1) + "…" : Substring(line)
        return "“\(short)”"
    }

    /// "Mail", "Mail and Notes", "Mail, Notes and Slack".
    static func ago(_ date: Date, now: Date) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "now" }
        if minutes < 60 { return "\(minutes) min ago" }
        return "\(minutes / 60) h ago"
    }
}
