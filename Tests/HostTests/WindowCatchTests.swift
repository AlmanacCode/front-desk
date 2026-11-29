// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire
import os

@testable import Host

/// Whose a new window is decides whether the agent desk takes it off the person's screen.
struct WindowCatchTests {
    private let desk = DeskFrame(x: 2_000, y: -900, width: 1_440, height: 900)
    private let pid: Int32 = 4_242

    private final class PersonInput: Sendable {
        let last = OSAllocatedUnfairLock<UserInput?>(initialState: nil)
    }

    private func catcher(_ person: PersonInput) -> WindowCatch {
        WindowCatch(personInput: { _ in person.last.withLock { $0 } }, onCatch: { _ in })
    }

    @Test func aWindowRightAfterTheAgentsInputIsTheAgents() {
        let person = PersonInput()
        let catcher = catcher(person)
        let start = ContinuousClock.now
        catcher.remember(pid, target: desk)
        catcher.agentActs(on: pid, at: start)
        #expect(catcher.isAgents(pid, at: start + .seconds(1)))
        #expect(!catcher.isAgents(pid, at: start + DeskTiming.agentWindow + .milliseconds(1)))
    }

    @Test func theAppsWindowIsThePersonsOnceTheyUsedItAfterTheAgent() {
        let person = PersonInput()
        let catcher = catcher(person)
        let start = ContinuousClock.now
        catcher.remember(pid, target: desk)
        catcher.agentActs(on: pid, at: start)
        person.last.withLock { $0 = UserInput(at: start + .milliseconds(500), typing: true) }
        #expect(!catcher.isAgents(pid, at: start + .seconds(1)))
    }

    @Test func anAppTheAgentOpenedGivesItsFirstWindowsForHalfAMinute() {
        let person = PersonInput()
        let catcher = catcher(person)
        let start = ContinuousClock.now
        catcher.remember(pid, target: desk)
        catcher.opened(pid, at: start)
        #expect(catcher.isAgents(pid, at: start + .seconds(20)))
        #expect(!catcher.isAgents(pid, at: start + DeskTiming.coldStart + .seconds(1)))
    }

    @Test func everyWindowOfTheDesksOwnBrowserIsTheAgentsAndAnUnwatchedAppKeepsItsOwn() {
        let person = PersonInput()
        let catcher = catcher(person)
        catcher.remember(pid, target: desk, everyWindow: true)
        person.last.withLock { $0 = UserInput(at: .now, typing: false) }
        #expect(catcher.isAgents(pid, at: .now + .seconds(600)))
        #expect(!catcher.isAgents(pid + 1, at: .now))
    }

    @Test func eachWindowStepsDownFromTheLastBelowTheDesksMenuBar() throws {
        let catcher = catcher(PersonInput())
        catcher.remember(pid, target: desk)
        let first = try #require(catcher.placement(for: pid))
        let second = try #require(catcher.placement(for: pid))
        #expect(first.origin.x > desk.x && first.origin.y > desk.y)
        #expect(second.origin.x > first.origin.x && second.origin.y > first.origin.y)
        #expect(first.desk == desk)
    }
}
