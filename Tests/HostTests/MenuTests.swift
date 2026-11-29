// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

@testable import Host

struct MenuTextTests {
    private let claude = WorkingSession(session: SessionKey("claude:a"), nameTag: "Claude 1", apps: ["Mail"])
    private let codex = WorkingSession(session: SessionKey("codex:b"), nameTag: "Codex 1", apps: ["Slack", "Notes"])

    @Test func theHeaderSaysWhoIsWorking() {
        #expect(MenuText.header(working: [], switchesOff: []) == "No agents working")
        #expect(MenuText.header(working: [claude], switchesOff: []) == "Claude 1 is using Mail")
        #expect(MenuText.header(working: [claude, codex], switchesOff: []) == "2 agents working")
    }

    @Test func aSwitchTurnedOffComesFirst() {
        #expect(
            MenuText.header(working: [claude], switchesOff: [.screenRecording])
                == "Agents can't see the apps they work in")
        #expect(
            MenuText.header(working: [], switchesOff: [.accessibility, .screenRecording])
                == "Agents can't use your apps")
    }

    @Test func aWaitingAgentSaysWhoItWaitsFor() {
        let waiting = WorkingSession(
            session: SessionKey("codex:b"), nameTag: "Codex 1", apps: ["Slack"], waitingIn: "Slack")
        #expect(MenuText.row(waiting) == "Codex 1 is waiting for you in Slack")
    }

    @Test func recentlySpeaksPlainWords() {
        let now = Date()
        let session = SessionKey("codex:b")
        var row = HostModel.RecentRow(
            session: session, nameTag: "Codex 1", app: "Slack", steps: [.read, .typed("hi"), .pressed("return")],
            actions: 2, latest: now.addingTimeInterval(-180))
        #expect(MenuText.recent(row, now: now) == "Codex 1 · Slack · 2 actions · 3 min ago")
        row.steps.append(.stoppedByUser)
        #expect(MenuText.recent(row, now: now) == "Codex 1 · Slack · stopped by you · 3 min ago")
        let cut = HostModel.RecentRow(
            session: session, nameTag: "Claude 1", app: "Notes", steps: [.typed("x"), .cutOff], actions: 1,
            latest: now)
        #expect(MenuText.recent(cut, now: now) == "Claude 1 · Notes · cut off, may have run · now")
        let looked = HostModel.RecentRow(
            session: session, nameTag: "Claude 1", app: nil, steps: [.stoppedByUser], actions: 0, latest: now)
        #expect(MenuText.recent(looked, now: now) == "Claude 1 · stopped by you · now")
        #expect(MenuText.ago(now.addingTimeInterval(-7_300), now: now) == "2 h ago")
    }

    @Test func stepsReadAsPlainSentences() {
        #expect(MenuText.step(.read, app: "Slack") == "Read Slack")
        #expect(MenuText.step(.clicked(label: "Reply", button: .left, count: 1), app: "Slack") == "Clicked “Reply”")
        #expect(
            MenuText.step(.clicked(label: nil, button: .right, count: 1), app: nil)
                == "Right-clicked a point in the window")
        #expect(MenuText.step(.typed("Thanks, on it!"), app: "Slack") == "Typed “Thanks, on it!”")
        #expect(MenuText.step(.screenshot, app: "Mail") == "Took a screenshot of Mail")
        #expect(MenuText.step(.keptOut, app: "Keychain Access") == "Kept out of Keychain Access")
        #expect(MenuText.step(.menu(["File", "Save"]), app: nil) == "Chose File > Save from the menu")
        let long = String(repeating: "a", count: 60)
        #expect(MenuText.step(.typed(long), app: nil) == "Typed “" + String(repeating: "a", count: 39) + "…”")
        #expect(MenuText.step(.pasted("one\ntwo"), app: nil) == "Pasted “one two”")
    }

    @Test func listsReadAsASentence() {
        #expect(["Mail"].spokenList == "Mail")
        #expect(["Mail", "Notes"].spokenList == "Mail and Notes")
        #expect(["Mail", "Notes", "Slack"].spokenList == "Mail, Notes and Slack")
    }
}

@MainActor
struct HostModelTests {
    @Test func theGlyphFollowsTheSwitchesThenTheWork() {
        let model = HostModel()
        #expect(model.glyph == .idle)
        model.apply(.working([WorkingSession(session: SessionKey("claude:a"), nameTag: "Claude 1", apps: ["Mail"])]))
        #expect(model.glyph == .working)
        model.update([PermissionStatus(permission: .screenRecording, granted: false)])
        #expect(model.glyph == .needsYou)
    }

    @Test func recentlyKeepsTheNewestFirstAndForgetsYesterday() {
        let model = HostModel()
        let now = Date()
        let a = SessionKey("a")
        let b = SessionKey("b")
        model.apply(
            .happened(
                RecentEntry(
                    session: a, nameTag: "A", app: nil, step: .stoppedByUser, at: now.addingTimeInterval(-90_000))
            ),
            now: now)
        model.apply(.happened(RecentEntry(session: b, nameTag: "B", app: nil, step: .stoppedByUser, at: now)), now: now)
        #expect(model.recent.map(\.nameTag) == ["B"])
    }

    @Test func recentlyHasOneRowPerSessionPerApp() {
        let model = HostModel()
        let now = Date()
        let claude = SessionKey("claude:a")
        let codex = SessionKey("codex:b")
        for (session, agent, app, step) in [
            (claude, "Claude 1", "Mail", RecentStep.read),
            (claude, "Claude 1", "Mail", .typed("hi")),
            (codex, "Codex 1", "Slack", .read),
            (claude, "Claude 1", "Mail", .pressed("return")),
            (claude, "Claude 1", "Notes", .read),
        ] {
            model.apply(
                .happened(RecentEntry(session: session, nameTag: agent, app: app, step: step, at: now)), now: now)
        }
        #expect(model.recent.map(\.app) == ["Notes", "Mail", "Slack"])
        #expect(model.recent[1].steps == [.read, .typed("hi"), .pressed("return")])
        #expect(model.recent[1].actions == 2)
    }
}
