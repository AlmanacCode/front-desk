// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire
import os

@testable import Host

/// The keeper with stand-ins for the Mac: nothing here reads or moves the real keyboard. The
/// person's app is pid 1 (window 10); a hidden panel is pid 51, started by the agent's app, 7.
struct KeyboardKeeperTests {
    private final class Mac: Sendable {
        struct State {
            var focus = KeyboardFocus(front: 1, holder: 1, focusedElement: 1, window: 10)
            var activateWorks = true
            var activations: [Int32] = []
            var throughEngine: [Int32] = []
            var cancels = 0
            var reports: [KeyboardKeeper.Report] = []
        }

        let state = OSAllocatedUnfairLock(initialState: State())

        var senses: KeyboardKeeper.Senses {
            KeyboardKeeper.Senses(
                read: { [self] in state.withLock { $0.focus } },
                activate: { [self] pid in
                    state.withLock { state in
                        state.activations.append(pid)
                        guard state.activateWorks else { return }
                        state.focus = KeyboardFocus(front: pid, holder: pid, focusedElement: pid, window: 10)
                    }
                },
                throughEngine: { [self] pid, window in
                    state.withLock { state in
                        state.throughEngine.append(pid)
                        state.focus = KeyboardFocus(front: pid, holder: pid, focusedElement: pid, window: window)
                    }
                },
                cancelEngine: { [self] in state.withLock { $0.cancels += 1 } },
                responsible: { $0 == 51 ? 7 : nil },
                readsKeyFocus: true)
        }

        func keeper() -> KeyboardKeeper {
            KeyboardKeeper(senses: senses, onReport: { [self] report in state.withLock { $0.reports.append(report) } })
        }

        /// The hidden panel takes the keyboard; the person's app stays in front.
        func panelTakes() { state.withLock { $0.focus.holder = 51 } }
        var snapshot: State { state.withLock { $0 } }
    }

    /// Waits for the keeper's queued work, up to `limit`; returns how long it took.
    private func until(_ limit: Duration = .seconds(2), _ done: () -> Bool) async -> Duration? {
        let started = ContinuousClock.now
        while ContinuousClock.now - started < limit {
            if done() { return ContinuousClock.now - started }
            do {
                try await Task.sleep(for: .milliseconds(5))
            } catch {
                return nil
            }
        }
        return done() ? ContinuousClock.now - started : nil
    }

    /// The doctor says "yours" only on a reading of the window server's holder. A holder macOS did
    /// not give (the first acceptance run read none in its helper) is a gap, never "yours".
    @Test func itKnowsWhichAppsAgentsJustUsed() async {
        let keeper = Mac().keeper()
        #expect(keeper.lastAgentInput() == nil)
        _ = await keeper.before([7])
        #expect(keeper.agentUsed(7))
        #expect(!keeper.agentUsed(8))
        let last = keeper.lastAgentInput()
        #expect(last.map { ContinuousClock.now - $0 < .seconds(1) } == true)
    }

    @Test func anAppThatCameForwardGivesThePersonTheFrontBackFirst() async {
        let mac = Mac()
        mac.state.withLock { $0.focus = KeyboardFocus(front: 7, holder: 7, focusedElement: 7, window: 20) }
        let keeper = mac.keeper()
        #expect(await keeper.takeFrontBack(to: 1, from: 7))
        let snapshot = mac.snapshot
        #expect(snapshot.activations == [1])
        #expect(snapshot.reports == [KeyboardKeeper.Report(why: .input, returned: true, from: [7])])
        #expect(await keeper.now().lastReturn == .input)
    }

    @Test func anUnreadHolderIsNeverReportedAsYours() async {
        let mac = Mac()
        let keeper = mac.keeper()
        #expect(await keeper.state() == .yours)
        mac.state.withLock { $0.focus = KeyboardFocus(front: 1, holder: nil, focusedElement: 1, window: 10) }
        #expect(await keeper.state() == .partlyWatched)
        mac.state.withLock { $0.focus = KeyboardFocus(front: 1, holder: 51, focusedElement: 51, window: 10) }
        #expect(await keeper.state() == .elsewhere)
    }

    @Test func stopEndsTheCallsInFlightAndGivesTheKeyboardBack() async {
        let mac = Mac()
        let keeper = mac.keeper()
        mac.panelTakes()
        keeper.stop()
        let took = await until { mac.snapshot.focus.holder == 1 && mac.snapshot.cancels >= 1 }
        #expect(took != nil)
        #expect(await keeper.now().lastReturn == .stop)
    }

    @Test func stopWithNothingHeldStillGivesTheKeyboardBack() async {
        let mac = Mac()
        let keeper = mac.keeper()
        mac.panelTakes()
        keeper.stop()
        #expect(await until { mac.snapshot.focus.holder == 1 } != nil)
        #expect(mac.snapshot.cancels == 1)
    }

    @Test func aKeyIntoAPanelOfAnAppAnAgentUsedIsGivenBack() async {
        let mac = Mac()
        let keeper = mac.keeper()
        _ = await keeper.before([7])
        mac.panelTakes()
        keeper.personActed(typing: true, target: 51)
        #expect(await until { mac.snapshot.focus.holder == 1 } != nil)
        let report = await until { !mac.snapshot.reports.isEmpty }.flatMap { _ in mac.snapshot.reports.first }
        #expect(report?.why == .personActed)
        #expect(report?.from.contains(7) == true)
    }

    @Test func aKeyIntoThePersonsOwnLauncherIsLeftAlone() async {
        let mac = Mac()
        let keeper = mac.keeper()
        _ = await keeper.before([7])
        // A launcher of the person's, not started by any app an agent used.
        mac.state.withLock { $0.focus.holder = 60 }
        keeper.personActed(typing: true, target: 60)
        _ = await until(.milliseconds(200)) { false }
        #expect(mac.snapshot.activations.isEmpty)
        #expect(mac.snapshot.focus.holder == 60)
    }

    @Test func givingBackTriesTheEngineWhenActivationIsNotEnough() async {
        let mac = Mac()
        let keeper = mac.keeper()
        mac.state.withLock { $0.activateWorks = false }
        let before = await keeper.now()
        mac.panelTakes()
        #expect(await keeper.giveBack(to: before, .input))
        #expect(mac.snapshot.activations == [1])
        #expect(mac.snapshot.throughEngine == [1])
        // An input's own return is reported by its call, not counted as a return meanwhile.
        #expect(await keeper.now().returns == 0)
    }

    @Test func remotePanelElementsAreTold() {
        #expect(RemotePanel.isRemote(role: "AXTextField", windowAbsent: true, topLevelAbsent: true, owner: 7, of: 7))
        #expect(RemotePanel.isRemote(role: "AXTextField", windowAbsent: false, topLevelAbsent: false, owner: 51, of: 7))
        #expect(!RemotePanel.isRemote(role: "AXTextField", windowAbsent: false, topLevelAbsent: false, owner: 7, of: 7))
        #expect(!RemotePanel.isRemote(role: "AXMenuItem", windowAbsent: true, topLevelAbsent: true, owner: 7, of: 7))
        #expect(!RemotePanel.isRemote(role: nil, windowAbsent: true, topLevelAbsent: true, owner: nil, of: 7))
    }

    @Test func doctorSaysWhereTheKeyboardIs() {
        let host = Software(name: "Front Desk", version: "1.0.0")
        let on = [
            PermissionStatus(permission: .accessibility, granted: true),
            PermissionStatus(permission: .screenRecording, granted: true),
        ]
        let ready = EngineStatus(state: .ready, version: "0.63.2", commit: nil)
        for (state, line) in [
            (KeyboardState.yours, "✓ Keyboard: yours"),
            (.elsewhere, "! Keyboard: a panel or another window has focus. Pause keyboard input until focus returns."),
            (.partlyWatched, "! Keyboard: yours, but macOS does not say which window gets key presses"),
        ] {
            let safety = SafetyStatus(
                stopShortcut: .ready, activity: .ready, secureInput: false, secureInputHolder: nil, screen: .unlocked,
                keyboard: state, displayAwake: false)
            let text = Doctor.text(
                host: host, bundleID: "b", macOS: "14.6.0", permissions: on, engine: ready, safety: safety)
            #expect(text.contains(line))
        }
    }
}
