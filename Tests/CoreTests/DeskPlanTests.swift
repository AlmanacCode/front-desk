// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing

@testable import Core

/// The agent desk's displays meet the person's at one corner at most, wherever their screens are.
struct DeskPlanTests {
    /// A laptop with two monitors above it, as on the Mac the desk was first tried on.
    private let person = [
        Rect(x: 0, y: 0, width: 1_512, height: 982),
        Rect(x: -1_151, y: -1_080, width: 1_920, height: 1_080),
        Rect(x: 769, y: -1_080, width: 1_920, height: 1_080),
    ]

    @Test func theFirstDeskTouchesTheRightmostDisplayAtItsTopRightCornerOnly() throws {
        let origin = try #require(DeskPlan.origin(slot: 0, width: 1_440, height: 900, person: person))
        #expect(origin.x == 2_689 && origin.y == -1_980)
        let desk = Rect(x: origin.x, y: origin.y, width: 1_440, height: 900)
        #expect(DeskPlan.contact(desk, person: person) == .corner)
    }

    @Test func laterDesksStandBesideTheFirstAndTouchNoneOfThePersons() throws {
        let origin = try #require(DeskPlan.origin(slot: 2, width: 1_440, height: 900, person: person))
        #expect(origin.x == 2_689 + 2 * 1_440 && origin.y == -1_980)
        let desk = Rect(x: origin.x, y: origin.y, width: 1_440, height: 900)
        #expect(DeskPlan.contact(desk, person: person) == .apart)
    }

    @Test func ofTwoDisplaysWithOneRightEdgeTheDeskSitsAboveTheHigher() throws {
        let stacked = [Rect(x: 0, y: 0, width: 1_000, height: 800), Rect(x: 200, y: -600, width: 800, height: 600)]
        let origin = try #require(DeskPlan.origin(slot: 0, width: 500, height: 400, person: stacked))
        #expect(origin.x == 1_000 && origin.y == -1_000)
        #expect(DeskPlan.contact(Rect(x: 1_000, y: -1_000, width: 500, height: 400), person: stacked) == .corner)
    }

    @Test func edgesAndOverlapsAreTold() {
        let screen = Rect(x: 0, y: 0, width: 100, height: 100)
        #expect(DeskPlan.contact(Rect(x: 100, y: 10, width: 50, height: 50), person: [screen]) == .edge)
        #expect(DeskPlan.contact(Rect(x: 90, y: 90, width: 50, height: 50), person: [screen]) == .overlap)
        #expect(DeskPlan.contact(Rect(x: 100, y: -50, width: 50, height: 50), person: [screen]) == .corner)
        #expect(DeskPlan.contact(Rect(x: 101, y: -50, width: 50, height: 50), person: [screen]) == .apart)
    }

    @Test func noPersonDisplayMeansNoPlace() {
        #expect(DeskPlan.origin(slot: 0, width: 100, height: 100, person: []) == nil)
        #expect(DeskPlan.name(slot: 0) == "Agent Desk" && DeskPlan.name(slot: 1) == "Agent Desk 2")
    }
}
