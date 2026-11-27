// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The host's owner of "your keyboard stays yours", as a call reaches it. The host fills it from
/// the window server, Accessibility and its activity tap; tests fill it with fakes.
public struct Keyboard: Sendable {
    /// Where the keyboard is just before an input to the processes in `targets`. The targets are
    /// remembered for a while, so the person's key press that reaches one of them while it is not
    /// in front is caught even after the call ends.
    public var before: @Sendable (_ targets: Set<Int32>) async -> KeyboardFocus
    /// Where the keyboard is now.
    public var now: @Sendable () async -> KeyboardFocus
    /// Gives the keyboard back to the app and window of `to`, and says whether a fresh reading shows
    /// it there.
    public var giveBack: @Sendable (_ to: KeyboardFocus, _ why: KeyboardReturn) async -> Bool
    /// Whether keys or text sent to the app's window would reach a panel another process draws.
    public var reachesRemotePanel: @Sendable (_ pid: Int32, _ window: Int) async -> Bool

    public init(
        before: @escaping @Sendable (Set<Int32>) async -> KeyboardFocus,
        now: @escaping @Sendable () async -> KeyboardFocus,
        giveBack: @escaping @Sendable (KeyboardFocus, KeyboardReturn) async -> Bool,
        reachesRemotePanel: @escaping @Sendable (Int32, Int) async -> Bool
    ) {
        self.before = before
        self.now = now
        self.giveBack = giveBack
        self.reachesRemotePanel = reachesRemotePanel
    }
}
