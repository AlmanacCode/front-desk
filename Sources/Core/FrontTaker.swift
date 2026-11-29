// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Who brought an app to the front: the person, or the app itself because of something an agent
/// did. The person does it with a click (its window, its Dock icon, a menu) or the keyboard (⌘-Tab
/// switches as ⌘ is let go; a launcher opens the app on Return). Any hardware click or key press
/// just before counts as the person's, even typing into their own app, so Front Desk never takes
/// the front away from them. Pure, so the rule is tested with chosen times.
public enum FrontTaker: Sendable, Equatable {
    case person
    case app

    /// - Parameters:
    ///   - sinceClick: time from the person's last mouse button press to the app coming forward;
    ///     nil when there was none.
    ///   - sinceKey: time from their last key press or modifier change.
    public static func of(
        sinceClick: Duration?, sinceKey: Duration?, window: Duration = Timing.personSwitch
    )
        -> FrontTaker
    {
        let recent = [sinceClick, sinceKey].compactMap { $0 }.contains { $0 >= .zero && $0 < window }
        return recent ? .person : .app
    }
}
