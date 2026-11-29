// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// What the Mac allows right now, read fresh by the host before a call acts. Both can change at
/// any moment, so nothing caches them.
public struct MacState: Sendable, Equatable {
    public let screen: ScreenState
    public let secureInput: SecureInput
    /// The input method the person types through (Japanese, Chinese, Korean…), or nil for a keyboard
    /// layout. It turns key presses into its own text in an app behind too, so text goes in by an
    /// exact insert instead of keys.
    public let inputMethod: String?
    /// Whether the person is holding Shift, Control, Option, Command or Fn: every app sees those as
    /// held while it handles an input, the agent's too.
    public let modifiersHeld: Bool

    public init(
        screen: ScreenState, secureInput: SecureInput, inputMethod: String? = nil, modifiersHeld: Bool = false
    ) {
        self.screen = screen
        self.secureInput = secureInput
        self.inputMethod = inputMethod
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
