// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// What the Mac allows right now, read fresh by the host before a call acts. Both can change at
/// any moment, so nothing caches them.
public struct MacState: Sendable, Equatable {
    public let screen: ScreenState
    public let secureInput: SecureInput
    /// Whether the person is holding Shift, Control, Option or Command (every app sees those as held
    /// while it handles an input, the agent's too), or a mouse button: they are in the middle of a
    /// click, a selection or a drag, whose events must all stay theirs.
    public let modifiersHeld: Bool

    public init(
        screen: ScreenState, secureInput: SecureInput, modifiersHeld: Bool = false
    ) {
        self.screen = screen
        self.secureInput = secureInput
        self.modifiersHeld = modifiersHeld
    }

    public enum SecureInput: Sendable, Equatable {
        case off
        /// `holder` is the app that turned it on, when macOS names one.
        case on(holder: String?)
    }

    /// Off the screen, input goes nowhere and windows cannot be read, so every action and read
    /// waits for the user to come back.
    public func checkScreen() throws(SessionError) {
        guard screen == .unlocked else { throw .screenUnavailable(screen) }
    }

    /// Blocks key presses and text writes, including paste and setting a field through Accessibility.
    public func checkTyping(line: Int? = nil) throws(InputError) {
        if case .on(let holder) = secureInput { throw .blocked(holder: holder, line: line) }
    }
}
