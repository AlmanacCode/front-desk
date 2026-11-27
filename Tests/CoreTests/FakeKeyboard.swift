// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import os

@testable import Core

/// The person's keyboard as the host's keeper reports it. The person's app (pid 1, window 10) is
/// in front and holds the keyboard until a test moves it.
final class FakeKeyboard: Sendable {
    private struct State {
        var focus = KeyboardFocus(front: 1, holder: 1, focusedElement: 1, window: 10)
        var targets: [Set<Int32>] = []
        var givenBack: [(to: KeyboardFocus, why: KeyboardReturn)] = []
        var giveBackWorks = true
        var remote: Set<Int32> = []
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    /// A process takes the keyboard while the person's app stays in front: a hidden panel that
    /// `app` started.
    func taken(by pid: Int32, startedBy app: Int32?) {
        state.withLock { state in
            state.focus.holder = pid
            state.focus.ownerApp = app
        }
    }

    /// The person switches to another app.
    func personSwitched(to pid: Int32) {
        state.withLock { state in
            state.focus.front = pid
            state.focus.holder = pid
            state.focus.focusedElement = pid
        }
    }

    /// The keeper gave the keyboard back meanwhile, for this reason.
    func keeperReturned(_ why: KeyboardReturn) {
        state.withLock { state in
            state.focus.returns += 1
            state.focus.lastReturn = why
        }
    }

    func givingBackFails() { state.withLock { $0.giveBackWorks = false } }
    func remotePanel(in pid: Int32) { state.withLock { _ = $0.remote.insert(pid) } }

    var targets: [Set<Int32>] { state.withLock { $0.targets } }
    var givenBack: [(to: KeyboardFocus, why: KeyboardReturn)] { state.withLock { $0.givenBack } }
    var focus: KeyboardFocus { state.withLock { $0.focus } }

    var keyboard: Keyboard {
        Keyboard(
            before: { [self] targets in
                state.withLock { state in
                    state.targets.append(targets)
                    return state.focus
                }
            },
            now: { [self] in focus },
            giveBack: { [self] to, why in
                state.withLock { state in
                    state.givenBack.append((to, why))
                    guard state.giveBackWorks else { return false }
                    state.focus.front = to.front
                    state.focus.holder = to.holder
                    state.focus.focusedElement = to.focusedElement
                    state.focus.ownerApp = nil
                    return true
                }
            },
            reachesRemotePanel: { [self] pid, _ in state.withLock { $0.remote.contains(pid) } })
    }
}
