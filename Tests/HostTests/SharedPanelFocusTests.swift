// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing

@testable import Host

@Suite("Shared file panel focus")
struct SharedPanelFocusTests {
    let now = ContinuousClock.now

    private func decide(
        owner: Int32?, holder: Int32? = 300, front: Int32? = 100, token: Int32? = 55,
        watching: Set<Int32> = [200], expired: Bool = false
    ) -> SharedPanelFocus.Decision {
        let panel = SharedPanelFocus(
            bridge: 300, token: 55, front: 100, watched: [200], deadline: expired ? now : now + .seconds(1))
        return panel.decide(
            holder: holder, currentFront: front, currentToken: token, currentWatch: watching, owner: owner, now: now)
    }

    @Test func onlyReleasesTheBackgroundClientThatOwnedTheView() {
        #expect(decide(owner: nil) == .waitForView)
        #expect(decide(owner: 200) == .release)
        #expect(decide(owner: 100, watching: [100, 200]) == .ignore)
        #expect(decide(owner: 301, watching: [200, 301]) == .ignore)
        #expect(decide(owner: 200, watching: []) == .ignore)
    }

    @Test func menuCanGiveTheKeyboardDirectlyToTheClient() {
        #expect(decide(owner: nil, holder: 200) == .release)
        #expect(decide(owner: nil, holder: 200, watching: [301]) == .ignore)
        #expect(decide(owner: nil, holder: 200, front: 200) == .ignore)
        #expect(decide(owner: nil, holder: 200, token: 56) == .ignore)
        #expect(decide(owner: nil, holder: 301, watching: [200, 301]) == .ignore)
    }

    @Test func aLateViewCannotReleaseAnotherPanelsFocus() {
        #expect(decide(owner: 200, holder: 400) == .ignore)
        #expect(decide(owner: 200, holder: nil) == .ignore)
        #expect(decide(owner: 200, front: 200) == .ignore)
        #expect(decide(owner: 200, token: 56) == .ignore)
        #expect(decide(owner: 200, token: nil) == .ignore)
        #expect(decide(owner: 200, expired: true) == .ignore)
    }

    @Test func countsOnlyCompletedTransfersFromConfirmedBackgroundPanels() {
        var history = PanelFocusHistory()
        history.changed(token: 55, target: 300, at: now)
        history.changed(token: 0, target: 300, at: now + .milliseconds(15))
        #expect(history.confirm(55) == false)
        #expect(history.summary == nil)

        history.changed(token: 56, target: 300, at: now)
        #expect(history.confirm(56) == true)
        #expect(history.confirm(56) == false)
        history.changed(token: 0, target: 400, at: now + .milliseconds(70))
        #expect(history.summary == nil)

        for (token, duration): (Int32, Int) in [(57, 96), (58, 32)] {
            history.changed(token: token, target: 300, at: now)
            #expect(history.confirm(token) == true)
            history.changed(token: 0, target: 300, at: now + .milliseconds(duration))
        }
        #expect(history.summary?.count == 2)
        #expect(history.summary?.lastMilliseconds == 32)
        #expect(history.summary?.longestMilliseconds == 96)
    }

    @Test func aSupersededGrantCannotConfirmOrFinishAfterStop() {
        var history = PanelFocusHistory()
        history.changed(token: 55, target: 300, at: now)
        history.changed(token: 56, target: 300, at: now)
        #expect(history.confirm(55) == false)
        #expect(history.confirm(56) == true)
        history.invalidate()
        history.changed(token: 0, target: 300, at: now + .milliseconds(32))
        #expect(history.summary == nil)
        #expect(history.token == nil)
    }
}
