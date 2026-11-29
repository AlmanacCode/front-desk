// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Who brought an app Front Desk opened to the front. The person does it with a click (its window,
/// its Dock icon, a menu) or the app switcher (⌘-Tab switches as ⌘ is let go); typing into their
/// own app never brings another app forward. Anything else is the app taking the front itself.
/// Pure, so the rule is tested with chosen times.
public enum FrontTaker: Sendable, Equatable {
    case person
    case app

    /// - Parameters:
    ///   - sinceClick: time from the person's last mouse button press to the app coming forward;
    ///     nil when there was none.
    ///   - sinceModifier: time from the last modifier key change (⌘, ⇧, ⌥, ⌃ pressed or let go).
    public static func of(
        sinceClick: Duration?, sinceModifier: Duration?, window: Duration = Timing.personSwitch
    ) -> FrontTaker {
        let recent = [sinceClick, sinceModifier].compactMap { $0 }.contains { $0 >= .zero && $0 < window }
        return recent ? .person : .app
    }
}
