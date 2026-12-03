// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing

@testable import Host

@Suite("FocusShieldRule")
struct FocusShieldRuleTests {
    @Test("drops keyFocusTaken for the user's frontmost app while an agent holds a background app")
    func dropsKeyFocusTakenForFrontApp() {
        let action = FocusShieldRule.processNotification(
            subtype: FocusShieldRule.ProcessNotification.keyFocusTaken,
            targetPID: 100,
            focusTheftID: 0,
            frontPID: 100,
            watched: [200],
            responsibleOf: { _ in nil })
        #expect(action == .drop)
    }

    @Test("releases focus theft when a watched background app reports keyFocusChanged")
    func releasesFocusTheftFromWatchedApp() {
        let action = FocusShieldRule.processNotification(
            subtype: FocusShieldRule.ProcessNotification.keyFocusChanged,
            targetPID: 200,
            focusTheftID: 440,
            frontPID: 100,
            watched: [200],
            responsibleOf: { _ in nil })
        #expect(action == .releaseFocusTheft(id: 440))
    }

    @Test("releases focus theft when a remote ViewBridge panel owned by a watched app steals focus")
    func releasesFocusTheftFromRemotePanel() {
        let action = FocusShieldRule.processNotification(
            subtype: FocusShieldRule.ProcessNotification.keyFocusChanged,
            targetPID: 1300,
            focusTheftID: 777,
            frontPID: 100,
            watched: [200],
            responsibleOf: { pid in pid == 1300 ? 200 : nil })
        #expect(action == .releaseFocusTheft(id: 777))
    }

    @Test("never interferes when no background app is watched")
    func passesWhenNoWatchedApps() {
        let action = FocusShieldRule.processNotification(
            subtype: FocusShieldRule.ProcessNotification.keyFocusTaken,
            targetPID: 100,
            focusTheftID: 440,
            frontPID: 100,
            watched: [],
            responsibleOf: { _ in nil })
        #expect(action == .pass)
    }

    @Test("drops deactivation and resign-key/main AppKit events for watched background apps only")
    func dropsAppKitResignEventsForBackgroundWatchedApps() {
        #expect(
            FocusShieldRule.shouldDropAppKitEvent(
                subtype: FocusShieldRule.AppKitSubtype.applicationDeactivated,
                pid: 200, frontPID: 100, watched: [200]))
        #expect(
            FocusShieldRule.shouldDropAppKitEvent(
                subtype: FocusShieldRule.AppKitSubtype.windowResignedKey,
                pid: 200, frontPID: 100, watched: [200]))
        #expect(
            FocusShieldRule.shouldDropAppKitEvent(
                subtype: FocusShieldRule.AppKitSubtype.windowResignedMain,
                pid: 200, frontPID: 100, watched: [200]))
        #expect(
            !FocusShieldRule.shouldDropAppKitEvent(
                subtype: FocusShieldRule.AppKitSubtype.windowResignedKey,
                pid: 100, frontPID: 100, watched: [100]))
        #expect(
            !FocusShieldRule.shouldDropAppKitEvent(
                subtype: 1,
                pid: 200, frontPID: 100, watched: [200]))
    }

    @Test("drops outside mouse clicks that would dismiss menus in a watched background app")
    func dropsOutsideMouseClicks() {
        #expect(
            FocusShieldRule.shouldDropOutsideMouseEvent(
                pid: 200, windowOwnerPID: 100, frontPID: 100, watched: [200], isOwnSyntheticEvent: false))
        #expect(
            !FocusShieldRule.shouldDropOutsideMouseEvent(
                pid: 200, windowOwnerPID: 200, frontPID: 100, watched: [200], isOwnSyntheticEvent: false))
        #expect(
            !FocusShieldRule.shouldDropOutsideMouseEvent(
                pid: 200, windowOwnerPID: 100, frontPID: 100, watched: [200], isOwnSyntheticEvent: true))
    }

    @Test("reroutes physical user keys misdirected to a watched background app or its panel")
    func reroutesMisdirectedUserKeys() {
        #expect(
            FocusShieldRule.keyEvent(
                isUserKey: true, targetPID: 200, frontPID: 100, watched: [200], responsibleOf: { _ in nil })
                == .rerouteToFront(pid: 100))
        #expect(
            FocusShieldRule.keyEvent(
                isUserKey: true, targetPID: 1300, frontPID: 100, watched: [200],
                responsibleOf: { $0 == 1300 ? 200 : nil }) == .rerouteToFront(pid: 100))
        #expect(
            FocusShieldRule.keyEvent(
                isUserKey: false, targetPID: 200, frontPID: 100, watched: [200], responsibleOf: { _ in nil }) == .pass)
        #expect(
            FocusShieldRule.keyEvent(
                isUserKey: true, targetPID: 100, frontPID: 100, watched: [200], responsibleOf: { _ in nil }) == .pass)
    }
}
