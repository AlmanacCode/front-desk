// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

@testable import Host

/// The person's side of an ask in the menu: the badge, the Needs you rows, Recently.
@MainActor
struct AskMenuTests {
    private let start = ContinuousClock.Instant.now
    private let chrome = App(pid: 40, name: "Google Chrome", bundleID: "com.google.Chrome")

    private func ask(_ reason: AskReason = .signIn) -> Ask {
        var asks = Asks(start: 0xA7F2)
        return asks.open(
            session: SessionKey("codex:1"), agent: "Codex", nameTag: "Codex 1", reason: reason, app: chrome,
            window: Window(pid: 40, number: 400, title: "Sign in", frame: nil), at: start)
    }

    @Test func anOpenAskPutsTheDotOnTheGlyphUntilItEnds() {
        let model = HostModel()
        var asks = Asks(start: 0xA7F2)
        let open = asks.open(
            session: SessionKey("codex:1"), agent: "Codex", nameTag: "Codex 1", reason: .signIn, app: chrome,
            window: nil, at: start)
        model.apply(.asks([open]))
        #expect(model.glyph == .needsYou)
        #expect(model.asks.map(\.id) == ["a7f3"])
        let declined = asks.decline(open.id, at: start)
        model.apply(.asks([declined].compactMap { $0 }))
        #expect(model.asks.isEmpty)
        #expect(model.glyph == .idle)
    }

    @Test func needsYouSaysWhoAsksForWhatAndHowLongAgo() {
        let open = ask()
        #expect(MenuText.ask(open, now: start) == "Codex 1 needs you to sign in to Google Chrome")
        #expect(
            MenuText.ask(open, now: start + .seconds(185))
                == "Codex 1 needs you to sign in to Google Chrome · asked 3 min ago")
        var asks = Asks(start: 0)
        let front = asks.open(
            session: SessionKey("codex:1"), agent: "Codex", nameTag: "Codex 1", reason: .front, app: chrome,
            window: nil, at: start)
        let turn = asks.personsTurn(front.id, at: start) ?? front
        #expect(MenuText.ask(turn, now: start) == "Your turn: Codex 1 asked you for a step in Google Chrome")
    }

    @Test func recentlyRecordsThePersonsOwnTurn() {
        #expect(MenuText.step(.personDid(.signIn), app: "Google Chrome") == "You signed in to Google Chrome")
        #expect(MenuText.step(.personDid(.front), app: "Notes") == "You did a step in Notes")
    }

    @Test func thePersonsOwnWindowOffersCarryOnAndKeepIt() {
        var asks = Asks(start: 0)
        let mine = asks.open(
            session: SessionKey("codex:1"), agent: "Codex", nameTag: "Codex 1", reason: .yourWindow, app: chrome,
            window: Window(pid: 40, number: 400, title: "Budget 2027", frame: nil), at: start)
        let face = AskFace(mine, look: .asking)
        #expect(face.headline == "Codex 1 is waiting for you")
        #expect(face.primary == "Carry on")
        #expect(face.secondary == "Keep it")
        #expect(!mine.raisesWindow)
        #expect(MenuText.ask(mine, now: start) == "Codex 1 is waiting for you in Google Chrome")
    }

    @Test func theFaceSaysWhatTheAskSays() {
        let face = AskFace(ask(), look: .asking)
        #expect(face.headline == "Hey, can you sign in to Google Chrome?")
        #expect(face.primary == "Sign in")
        #expect(AskFace(ask(.front), look: .asking).primary == "Show me")
    }
}
