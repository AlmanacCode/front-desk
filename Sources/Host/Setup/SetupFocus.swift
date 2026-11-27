// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core

enum SetupFocus: Equatable {
    case userClick
    case setupStep

    func takesKeyboard(lastInput: UserInput?, now: ContinuousClock.Instant) -> Bool {
        self == .userClick
    }
}

extension SetupLaunch {
    var focus: SetupFocus { self == .user ? .userClick : .setupStep }
}
