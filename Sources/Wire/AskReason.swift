// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Why an agent needs the person: the words on the ask, and what counts as done. An agent names
/// one with `computer ask <reason>`; Front Desk raises `front` itself, when an input works only
/// with its app in front.
public enum AskReason: String, Sendable, Codable, CaseIterable {
    /// A sign-in or password: the agent never types it. Front Desk raises it for a secure field.
    case signIn = "sign-in"
    case captcha
    /// Card numbers and payment details, which the agent never types either.
    case payment
    /// Any other step only the person can do.
    case step
    /// The input takes effect only with its app in front, which Front Desk never does for an agent.
    case front
    /// The person is using the window the agent holds: Carry on gives it back, Keep it makes it
    /// theirs.
    case yourWindow = "your-window"

    /// Opening a downloaded app for the first time can ask for approval from the person.
    case firstOpen = "first-open"

    /// The reasons `computer ask` takes. The remaining reasons are Front Desk's own.
    public static let agentReasons: [AskReason] = [.signIn, .captcha, .payment, .step]

    /// While the person handles one of these, nobody reads or captures the window: they may type a
    /// password or a card number in it.
    public var isPrivate: Bool {
        switch self {
        case .signIn, .payment: true
        case .captcha, .step, .front, .firstOpen, .yourWindow: false
        }
    }
}
