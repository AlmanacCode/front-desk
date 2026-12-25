// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation
public import Wire

/// What `Sessions` tells the host's menu. The menu shows nothing it did not hear here.
public enum SessionEvent: Sendable, Equatable {
    /// Every session holding apps, after any change to them.
    case working([WorkingSession])
    /// Something the user should be able to look back on in Recently.
    case happened(RecentEntry)
    /// A session let go of its last app: its engine session and agent cursor should go.
    case released(EngineSession)
    /// A call of the session showed the agent this window, which it is working in now. The live
    /// view puts the session's tile on it and brings that tile to the front.
    case workingIn(WorkingWindow)
    /// Every ask, open or just resolved, after any change: the tiles and the menu show the open
    /// ones, and the host hands the person back once one in their hands is done.
    case asks([Ask])
    /// An input yielded to the person in this exact held window.
    case yieldedToPerson(WorkingWindow)
}

/// The window a session is working in, as its latest call left it.
public struct WorkingWindow: Sendable, Equatable {
    public let session: SessionKey
    public let agent: String
    /// The name the session's agent cursor wears ("Claude 2").
    public let nameTag: String
    public let app: App
    public let window: Window

    public init(session: SessionKey, agent: String, nameTag: String, app: App, window: Window) {
        self.session = session
        self.agent = agent
        self.nameTag = nameTag
        self.app = app
        self.window = window
    }
}

/// An agent that holds at least one app.
public struct WorkingSession: Sendable, Equatable {
    public let session: SessionKey
    public let nameTag: String
    /// App names, in the order the session took them.
    public let apps: [String]
    /// The app whose user the agent is waiting for, while it waits.
    public let waitingIn: String?

    public init(session: SessionKey, nameTag: String, apps: [String], waitingIn: String? = nil) {
        self.session = session
        self.nameTag = nameTag
        self.apps = apps
        self.waitingIn = waitingIn
    }
}

/// One step of Recently, for one session in one app.
public struct RecentEntry: Sendable, Equatable {
    public let session: SessionKey
    public let nameTag: String
    /// Nil for a step that names no app (a Stop of an agent that held none).
    public let app: String?
    public let step: RecentStep
    /// Wall-clock time, because Recently shows "3 min ago".
    public let at: Date

    public init(session: SessionKey, nameTag: String, app: String?, step: RecentStep, at: Date) {
        self.session = session
        self.nameTag = nameTag
        self.app = app
        self.step = step
        self.at = at
    }
}

/// What an agent did, or what happened to it, in words the menu turns into plain sentences.
/// Labels and text come from the app as the agent saw it; typed text is shortened by the menu.
public enum RecentStep: Sendable, Equatable {
    case read
    case screenshot
    /// `label` is the element's name, or nil for a click at a point of a screenshot.
    case clicked(label: String?, button: Click.Button, count: Int)
    case typed(String)
    case pasted(String)
    case pressed(String)
    case set(label: String?, value: String)
    case scrolled(ScrollDirection)
    case dragged
    case selected(String)
    case chose(action: String, label: String?)
    case menu([String])
    /// The agent waited for the user to pause.
    case waited
    case keptOut
    case stoppedByUser
    /// The agent's command ended before it heard the answer; what ran is unknown to it.
    case cutOff
    /// An action whose effect nobody knows, because the app or Front Desk stopped answering.
    case mayNotHaveRun
    /// An input took the person's keyboard, or the person took the Mac back, and Front Desk gave
    /// them their keyboard back.
    case keyboardReturned
    /// The person did what the agent asked them for: signed in, or did the step.
    case personDid(AskReason)
    /// An input changed the person's clipboard and Front Desk could not put theirs back.
    case clipboardChanged

    /// Whether the step changed something in the app, as opposed to reading or a note.
    public var isAction: Bool {
        switch self {
        case .clicked, .typed, .pasted, .pressed, .set, .scrolled, .dragged, .selected, .chose, .menu: true
        case .read, .screenshot, .waited, .keptOut, .stoppedByUser, .cutOff, .mayNotHaveRun,
            .keyboardReturned, .personDid, .clipboardChanged:
            false
        }
    }
}
