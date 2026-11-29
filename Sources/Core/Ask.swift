// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// One moment an agent needs the person: a sign-in, a password field, an input only the app in
/// front takes, or a step the agent named. The agent waits on it; the person sees it on the
/// agent's tile and in the menu, answers when they choose, and the agent carries on.
public struct Ask: Sendable, Equatable {
    /// Short and unique among the asks alive now, so an agent can type it: "a7f3".
    public let id: String
    public let session: SessionKey
    /// The agent's name, for its icon ("Codex").
    public let agent: String
    /// The name its cursor wears ("Codex 2"), so the ask and the cursor say the same.
    public let nameTag: String
    public let reason: AskReason
    public let app: App
    /// The window the person is asked to use; nil when the app has none open.
    public let window: Window?
    /// The element whose going away means done: the secure field, or the one the agent named.
    public let untilGone: Gone?
    /// What the agent was about to do, in Front Desk's words ("click “Data”"), for `front`.
    public let step: String?
    /// The agent's own line for the person. Shown second and marked as the agent's, never as the
    /// headline: a page could steer an agent into asking for something else.
    public let says: String?
    public let openedAt: ContinuousClock.Instant
    public internal(set) var phase: Phase
    /// When the agent last waited on it; an ask nobody waits on is withdrawn.
    public internal(set) var lastWaited: ContinuousClock.Instant
    /// When it was done, declined or withdrawn; it is kept a while after, for the agent to hear.
    public internal(set) var endedAt: ContinuousClock.Instant?

    public struct Gone: Sendable, Equatable {
        public let id: ElementID
        public let identity: ElementIdentity?
        /// Identities compare only within the read lineage they came from.
        public let lineage: String?

        public init(id: ElementID, identity: ElementIdentity?, lineage: String?) {
            self.id = id
            self.identity = identity
            self.lineage = lineage
        }
    }

    public enum Phase: Sendable, Equatable {
        /// Shown; the person has not answered.
        case waiting
        /// The person chose to do it: Front Desk put the window in front for them at `since`.
        case personsTurn(since: ContinuousClock.Instant)
        case done(Done, at: ContinuousClock.Instant)
        /// The person chose Not now.
        case declined
        case expired(Expiry)
    }

    /// How Front Desk knew the person had finished.
    public enum Done: Sendable, Equatable {
        /// The app no longer needs first-open approval.
        case appCanOpen
        case elementGone
        /// The window's title changed: the page moved on (a sign-in usually lands somewhere new).
        case windowChanged
        case windowClosed
        /// They used the window, then went back to other work.
        case personLeft
        /// They pressed Done.
        case personSaidDone
    }

    public enum Expiry: Sendable, Equatable {
        /// Nobody answered in `Timing.askLifetime`.
        case unanswered
        /// The agent stopped waiting for it.
        case abandoned
        /// The person stopped the agent.
        case stopped
    }

    public init(
        id: String, session: SessionKey, agent: String, nameTag: String, reason: AskReason, app: App,
        window: Window?, untilGone: Gone? = nil, step: String? = nil, says: String? = nil,
        at now: ContinuousClock.Instant
    ) {
        self.id = id
        self.session = session
        self.agent = agent
        self.nameTag = nameTag
        self.reason = reason
        self.app = app
        self.window = window
        self.untilGone = untilGone
        self.step = step
        self.says = says
        openedAt = now
        phase = .waiting
        lastWaited = now
    }

    /// Waiting for the person, or in their hands.
    public var isOpen: Bool {
        switch phase {
        case .waiting, .personsTurn: true
        case .done, .declined, .expired: false
        }
    }

    public var isPersonsTurn: Bool {
        if case .personsTurn = phase { return true }
        return false
    }

    // The words. Front Desk's own headline names the app, so a mismatch with the agent's line shows.

    /// "Hey, can you sign in to Google Chrome?"
    public var headline: String {
        let app = ElementText.clean(app.name)
        return switch reason {
        case .signIn: "Hey, can you sign in to \(app)?"
        case .captcha: "Hey, can you prove you're human in \(app)?"
        case .payment: "Hey, can you enter the payment details in \(app)?"
        case .step: "Hey, can you do a step in \(app)?"
        case .front: "Hey, can you do one step in \(app)?"
        case .firstOpen: "Hey, can you open \(app) once?"
        case .yourWindow: "\(nameTag) is waiting for you"
        }
    }

    /// One line of why, under the headline.
    public var why: String {
        let place = window.map { "“\(ElementText.clean($0.title))”" }.flatMap { $0 == "“”" ? nil : $0 }
        switch reason {
        case .yourWindow:
            let window = place ?? "this window"
            return "You're using \(window), where \(nameTag) works. Carry on lets it go on; Keep it makes the "
                + "window yours."
        case .front:
            let wanted = step.map { "\(nameTag) wanted to \($0)" } ?? "\(nameTag)'s next step"
            return
                "\(wanted), which works only with \(ElementText.clean(app.name)) in front. It waits until you're done."
        case .firstOpen:
            return "macOS may ask you to approve this download. \(nameTag) waits until it can open the app."
        case .signIn, .captcha, .payment, .step:
            let needs = place.map { "\(nameTag) needs it to carry on in \($0)." } ?? "\(nameTag) needs it to carry on."
            return needs + " It waits until you're done."
        }
    }

    /// The primary button.
    public var primary: String {
        switch reason {
        case .signIn: "Sign in"
        case .firstOpen: "Open app"
        case .captcha, .payment, .step, .front: "Show me"
        case .yourWindow: "Carry on"
        }
    }

    /// The second button: Not now, or, in the person's own window, Keep it.
    public var secondary: String {
        reason == .yourWindow ? "Keep it" : "Not now"
    }

    /// Whether the primary button brings the window in front for the person. In their own window
    /// it only gives the agent its turn back.
    public var raisesWindow: Bool {
        reason != .yourWindow
    }

    /// The ask in a menu row and a notification: "Codex 1 needs you to sign in to Google Chrome".
    public var summary: String {
        let app = ElementText.clean(app.name)
        return switch reason {
        case .signIn: "\(nameTag) needs you to sign in to \(app)"
        case .captcha: "\(nameTag) needs you to prove you're human in \(app)"
        case .payment: "\(nameTag) needs you to enter payment details in \(app)"
        case .step, .front: "\(nameTag) needs you for a step in \(app)"
        case .firstOpen: "\(nameTag) needs you to open \(app) once"
        case .yourWindow: "\(nameTag) is waiting for you in \(app)"
        }
    }
}
