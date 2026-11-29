// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import Core

/// The ask state machine on its own: one open ask per session, joined on retry, answered by the
/// person, withdrawn when nobody waits, and the privacy hold while a sign-in is in their hands.
struct AsksTests {
    private let start = ContinuousClock.Instant.now
    private let chrome = App(pid: 40, name: "Google Chrome", bundleID: "com.google.Chrome")
    private let window = Window(pid: 40, number: 400, title: "Sign in", frame: nil)
    private let codex = SessionKey("codex:1")
    private let claude = SessionKey("claude:1")

    private func open(
        _ asks: inout Asks, _ session: SessionKey, _ reason: AskReason = .signIn, at offset: Duration = .zero
    ) -> Ask {
        asks.open(
            session: session, agent: "Codex", nameTag: "Codex 1", reason: reason, app: chrome, window: window,
            at: start + offset)
    }

    @Test func theSameNeedJoinsTheOpenAskAndAnotherReplacesIt() {
        var asks = Asks(start: 0xA7F2)
        let first = open(&asks, codex)
        #expect(first.id == "a7f3")
        #expect(open(&asks, codex, at: .seconds(5)).id == first.id)
        let front = open(&asks, codex, .front)
        #expect(front.id != first.id)
        #expect(asks.open.map(\.id) == [front.id])
        // Another agent's ask stands beside it.
        let other = open(&asks, claude)
        #expect(asks.open.map(\.id) == [front.id, other.id])
    }

    @Test func idsStartWithALetterSoTheyNeverReadAsElementIDs() {
        #expect(Asks.name(0x1234) == "a234")
        #expect(Asks.name(0x1_0005) == "a005")
    }

    @Test func thePersonsAnswerMovesTheAsk() {
        var asks = Asks(start: 1)
        let ask = open(&asks, codex)
        let r1 = asks.done(ask.id, .personSaidDone, at: start)
        #expect(r1 != nil)
        let r2 = asks.personsTurn(ask.id, at: start)
        #expect(r2 == nil, "a done ask cannot be opened again")
        let second = open(&asks, codex, .front)
        let r3 = asks.personsTurn(second.id, at: start)
        #expect(r3?.isPersonsTurn == true)
        let r4 = asks.decline(second.id, at: start)
        #expect(r4?.phase == .declined)
        let r5 = asks.decline(second.id, at: start)
        #expect(r5 == nil)
        #expect(asks.current(for: codex)?.phase == .declined, "the agent still hears how it ended")
        asks.heard(second.id)
        #expect(asks.current(for: codex) == nil)
    }

    @Test func anAskNobodyWaitsOnIsWithdrawnButNotWhileThePersonIsOnIt() {
        var asks = Asks(start: 1)
        let waiting = open(&asks, codex)
        let handled = open(&asks, claude)
        _ = asks.personsTurn(handled.id, at: start)
        let r6 = asks.sweep(at: start + .seconds(119))
        #expect(r6 == false)
        let r7 = asks.sweep(at: start + .seconds(120))
        #expect(r7)
        #expect(asks.ask(waiting.id)?.phase == .expired(.abandoned))
        #expect(asks.ask(handled.id)?.isPersonsTurn == true)
        let r8 = asks.sweep(at: start + Timing.askLifetime)
        #expect(r8)
        #expect(asks.ask(handled.id)?.phase == .expired(.unanswered))
    }

    @Test func waitingKeepsAnAskAliveAndResolvedAsksAreForgottenLater() {
        var asks = Asks(start: 1)
        let ask = open(&asks, codex)
        _ = asks.waited(nil, by: codex, at: start + .seconds(100))
        let r9 = asks.sweep(at: start + .seconds(200))
        #expect(r9 == false)
        let foreign = asks.waited(ask.id, by: claude, at: start)
        #expect(foreign == nil, "another session cannot wait on it")
        _ = asks.decline(ask.id, at: start + .seconds(100))
        _ = asks.sweep(at: start + .seconds(100) + Timing.askKept)
        #expect(asks.ask(ask.id) == nil)
    }

    @Test func onlyASignInInThePersonsHandsHoldsItsWindow() {
        var asks = Asks(start: 1)
        let front = open(&asks, codex, .front)
        _ = asks.personsTurn(front.id, at: start)
        #expect(asks.holding(window) == nil)
        let signIn = open(&asks, claude)
        #expect(asks.holding(window) == nil, "not before the person starts")
        _ = asks.personsTurn(signIn.id, at: start)
        #expect(asks.holding(window)?.id == signIn.id)
        _ = asks.done(signIn.id, .elementGone, at: start)
        #expect(asks.holding(window) == nil)
    }

    @Test func aStopWithdrawsTheAgentsAsks() throws {
        var asks = Asks(start: 1)
        let ask = open(&asks, codex)
        let r10 = asks.stopped([claude], at: start)
        #expect(r10 == false)
        let r11 = asks.stopped([codex], at: start)
        #expect(r11)
        #expect(asks.ask(ask.id)?.phase == .expired(.stopped))
        let stopped = try #require(asks.ask(ask.id))
        #expect(AskError.expired(stopped).problem.type == .userStopped)
    }

    @Test func theHeadlineIsFrontDesksAndTheAgentsWordsComeSecond() {
        var asks = Asks(start: 1)
        let ask = asks.open(
            session: codex, agent: "Codex", nameTag: "Codex 1", reason: .signIn, app: chrome, window: window,
            says: "Type your bank password here", at: start)
        #expect(ask.headline == "Hey, can you sign in to Google Chrome?")
        #expect(ask.why == "Codex 1 needs it to carry on in “Sign in”. It waits until you're done.")
        #expect(ask.says == "Type your bank password here")
        #expect(ask.primary == "Sign in")
        let front = asks.open(
            session: claude, agent: "Claude Code", nameTag: "Claude Code", reason: .front, app: chrome,
            window: window, step: "click “Data”", at: start)
        #expect(front.headline == "Hey, can you do one step in Google Chrome?")
        #expect(
            front.why.hasPrefix("Claude Code wanted to click “Data”, which works only with Google Chrome in front."))
    }
}
