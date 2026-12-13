// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// What a session has built up across its calls: its element IDs and, per window, the latest
/// revision (which new reads are matched against) and the baseline (what the agent last saw,
/// which the next output's diff is taken against). Only one call of a session uses it at a time.
public struct SessionState: Sendable {
    public var ids = ElementIDs()
    /// The newest revision of each window, from any read. IDs carry forward from it.
    public var revisions: [Window: Revision] = [:]
    /// What the agent last saw of each window. Moves only with printed output.
    public var baselines: [Window: StateText.Baseline] = [:]
    /// Every element ID the agent has been shown, so removal summaries name only those.
    public var seen: Set<ElementID> = []
    /// The window each element ID was issued in, so an ID can be traced to its app after it is gone.
    public var issuedIn: [ElementID: Window] = [:]
    /// The app and window used last: where commands without an ID go.
    public var current: Focus? {
        didSet {
            if let current { lastFocus[current.app.pid] = current }
        }
    }
    /// The window used last in each app, by pid: where code's app objects each go back to.
    public var lastFocus: [Int32: Focus] = [:]
    /// Windows explicitly selected by JavaScript, including handles created without printing a tree.
    var scriptWindows: Set<Window> = []
    /// Apps whose instructions this session has been given, by bundle ID.
    public var instructed: Set<String> = []
    /// The name the agent cursor wears for this session, unique among live sessions.
    public var nameTag: String?
    /// Whether the agent cursor is showing for this session.
    public var cursorShown = false
    /// The session's apps were released and its cursor ended since; the engine refuses calls that
    /// carry an ended name tag until the cursor is started again.
    public var cursorEnded = false
    /// Each app this session has chosen, by pid, so an element's app keeps its bundle ID (which the
    /// protected-app check reads) after the session has moved on to another app.
    public var apps: [Int32: App] = [:]
    /// When the agent was last shown each app's state, by the app's pid: input from the user after
    /// this means the agent's picture is out of date.
    public var lastOutput: [Int32: ContinuousClock.Instant] = [:]
    /// A sibling read does not refresh a window another agent may have edited.
    var lastWindowOutput: [Window: ContinuousClock.Instant] = [:]
    /// Apps released since the agent last saw them, by pid. Nothing watched them meanwhile, so the
    /// first action on one shows the state instead of acting.
    public var released: Set<Int32> = []
    /// Processes whose window took the person's keyboard during one of this session's inputs.
    /// Keys and text for them go only through the foreground route from then on.
    public var keyboardTakers: Set<Int32> = []
    /// What an app last copied for this agent. The person's clipboard was put back, so the agent's
    /// paste puts this in instead.
    public var copied: AgentCopy?
    /// The session's previous command, when its answer never reached the agent: the next output
    /// starts by saying it may have run.
    public var cutOff: String?

    public init() {}

    /// The app used last and, while it has one open, its window. An app with no window open (its
    /// last one closed, or it opened with none) is still the current app: its state says so, and
    /// its menu bar and menu shortcuts still take input, so the agent can open a window from there.
    public struct Focus: Sendable, Equatable {
        public let app: App
        public let window: Window?

        public init(app: App, window: Window?) {
            self.app = app
            self.window = window
        }

        /// The process that draws the window (a panel service for a sandboxed app's Save panel),
        /// or the app itself when no window is open.
        public var pid: Int32 { window?.pid ?? app.pid }

        /// Where an input to this focus goes.
        public var destination: Destination { window.map(Destination.window) ?? .app(app.pid) }

        /// The window, for what only a window has: its tree, its picture, its pixels.
        public func openWindow() throws(CallError) -> Window {
            guard let window else { throw .windowNotOpen(app: app.name) }
            return window
        }
    }

    /// A closed document can have thousands of elements. Keep the ID counter monotonic,
    /// but release its text, locators and old IDs as soon as closure is confirmed.
    mutating func forget(_ window: Window) {
        revisions[window] = nil
        baselines[window] = nil
        lastWindowOutput[window] = nil
        scriptWindows.remove(window)
        for (id, owner) in issuedIn where owner == window {
            issuedIn[id] = nil
            seen.remove(id)
        }
    }

    /// Records a revision as the window's newest.
    public mutating func store(_ revision: Revision) {
        revisions[revision.window] = revision
        for line in revision.lines where issuedIn[line.id] == nil {
            issuedIn[line.id] = revision.window
        }
    }

    /// The element with this ID in its window's newest revision.
    public func element(_ id: ElementID) -> (window: Window, element: Revision.Rendered)? {
        guard let window = issuedIn[id], let rendered = revisions[window]?.element(id) else { return nil }
        return (revisions[window]?.window ?? window, rendered)
    }
}
