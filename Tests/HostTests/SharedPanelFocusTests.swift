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
}
