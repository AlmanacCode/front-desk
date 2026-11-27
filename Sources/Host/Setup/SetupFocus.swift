// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core

/// Who brought a setup window up, which decides whether it may take the keyboard. Only the user's
/// own click on Front Desk (opening the app, Let's go, Fix it) takes it at once. A step setup
/// starts by itself (a relaunch, the next screen after a switch turns on, `computer setup`, a
/// login launch) shows its window without taking the keyboard, unless the user has touched nothing
/// for `Timing.setupIdleBeforeFocus`: then nothing they type can land in it by surprise.
enum SetupFocus: Equatable {
    case userClick
    case setupStep

    /// Whether the window may take the keyboard now. `lastInput` is the user's last key press,
    /// click or scroll anywhere; nil when none was ever seen.
    func takesKeyboard(lastInput: UserInput?, now: ContinuousClock.Instant) -> Bool {
        switch self {
        case .userClick: true
        case .setupStep: lastInput.map { now - $0.at >= Timing.setupIdleBeforeFocus } ?? true
        }
    }
}

extension SetupLaunch {
    /// Only an open by the user is their click; everything else is a step setup took itself.
    var focus: SetupFocus { self == .user ? .userClick : .setupStep }
}
