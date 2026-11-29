// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Where the person's key presses go right now. Read before and after every input an agent sends:
/// a background input must never leave the keyboard anywhere but where the person left it.
///
/// The front app is not enough. A panel that another process draws (a sandboxed app's Save panel)
/// can take the window server's key focus while the person's app stays in front and still looks
/// focused; their typing, copy and paste then go into the hidden panel. So the reading also holds
/// the window server's key-focus process and the process of Accessibility's focused element.
public struct KeyboardFocus: Sendable, Equatable {
    /// The app in front.
    public var front: Int32?
    /// The process the window server sends key presses to; nil where macOS does not say.
    public var holder: Int32?
    /// The process of the element Accessibility calls focused, system-wide.
    public var focusedElement: Int32?
    /// The front app's focused window, by window server number, to give the keyboard back to.
    public var window: Int?
    /// The app macOS holds responsible for `owner`, when that is another process: a sandboxed app's
    /// Save panel runs in a service of its own that the app started.
    public var ownerApp: Int32?
    /// How many times Front Desk has given the keyboard back so far. A count that rose during an
    /// input means the person's own input or a deadline took the Mac back meanwhile.
    public var returns: Int
    /// Why the latest return happened.
    public var lastReturn: KeyboardReturn?

    public init(
        front: Int32?, holder: Int32? = nil, focusedElement: Int32? = nil, window: Int? = nil,
        ownerApp: Int32? = nil, returns: Int = 0, lastReturn: KeyboardReturn? = nil
    ) {
        self.front = front
        self.holder = holder
        self.focusedElement = focusedElement
        self.window = window
        self.ownerApp = ownerApp
        self.returns = returns
        self.lastReturn = lastReturn
    }

    /// The process that receives the person's key presses: the window server's word first, then
    /// Accessibility's, then the front app.
    public var owner: Int32? { holder ?? focusedElement ?? front }

    /// Whether key presses reach the app in front.
    public var isWithFront: Bool {
        guard let front, let owner else { return true }
        return owner == front
    }
}

/// Why Front Desk gave the keyboard back.
public enum KeyboardReturn: String, Sendable, Equatable {
    /// An agent's input moved it.
    case input
    /// The person's keys were going into an app an agent had used.
    case personActed = "person_acted"
    /// The person pressed Stop.
    case stop
}

/// What one input did to the person's keyboard, from the readings around it.
public enum KeyboardVerdict: Sendable, Equatable {
    /// It is where it was, or macOS did not say.
    case kept
    /// It moved, and not into anything of the input's: the person switched apps, opened a launcher,
    /// or another app's prompt came up. Theirs to keep.
    case movedByPerson
    /// Front Desk gave it back while the input ran, for this reason.
    case returnedMeanwhile(KeyboardReturn)
    /// The input moved it away from the person: it must be given back.
    case taken(by: Int32?)

    /// Compares the readings before and after an input to `targets` (its app and window's
    /// processes). `personActed` is whether the person pressed a key or clicked anywhere since the
    /// input started; `personClicked` whether their latest input was a click.
    ///
    /// The keyboard is taken when it moved into the input's own app, or into a process that app
    /// started (its Save panel's service): the person's typing would land there. The person's own
    /// switch of the front app is theirs, and so is their click into the app. A move into anything
    /// else (their ⌘Space into Spotlight, another app's prompt) is not the input's doing and is
    /// left alone.
    public static func of(
        before: KeyboardFocus, after: KeyboardFocus, targets: Set<Int32>, personActed: Bool, personClicked: Bool
    ) -> KeyboardVerdict {
        if after.returns > before.returns { return .returnedMeanwhile(after.lastReturn ?? .input) }
        guard let was = before.owner, let now = after.owner else { return .kept }
        if after.front != before.front && personActed { return .movedByPerson }
        if was == now {
            guard after.front == now, before.front == now, targets.contains(now),
                let previous = before.window, let current = after.window, previous != current
            else { return .kept }
            return personClicked ? .movedByPerson : .taken(by: now)
        }
        let input = targets.contains(now) || after.ownerApp.map(targets.contains) == true
        guard input, !personClicked else { return .movedByPerson }
        return .taken(by: now)
    }
}
