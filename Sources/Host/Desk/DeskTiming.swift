// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The agent desk's durations.
enum DeskTiming {
    /// A desk display comes up in one to eight seconds, depending on how busy macOS is with the
    /// change; past this, its holder failed.
    static let displayUp: Duration = .seconds(20)
    /// After a desk display comes up, apps are still busy with the new arrangement this long.
    static let settle: Duration = .milliseconds(1_500)
    /// A new window belongs to the agent when the agent's input reached its app this recently and
    /// the person has not used the app since.
    static let agentWindow: Duration = .seconds(3)
    /// An app an agent opened may take this long to show every window it starts with.
    static let coldStart: Duration = .seconds(30)
    /// Accessibility's answer to a window move; an app slower than this is left where it is.
    static let move: Duration = .milliseconds(250)
    /// The agents' browser writes the port of its developer tools within a few seconds of starting.
    static let browserPort: Duration = .seconds(15)
    /// Between looks for the browser's port file and its first window.
    static let browserPoll: Duration = .milliseconds(50)
    /// After the first Accessibility read of the agents' browser, before its first window: AppKit
    /// runs a launched app's open-application handling once its main thread wakes, and a window
    /// shown before that handling comes forward with it.
    static let browserWake: Duration = .milliseconds(300)
    /// A developer-tools command's answer.
    static let browserCommand: Duration = .seconds(10)
    /// A browser asked to close gets this long before it is told to quit, and then as long again
    /// before it is ended.
    static let browserQuit: Duration = .seconds(2)
    /// A holder asked to let its display go exits at once; past this, it is ended.
    static let holderExit: Duration = .seconds(3)
    /// After a desk display had to go because the person's displays changed, the desk makes no new
    /// one for this long.
    static let refusal: Duration = .seconds(1_800)
    /// With no agent working and nothing left on the desk, its displays go after this long.
    static let idle: Duration = .seconds(120)

    static func milliseconds(_ duration: Duration) -> Int { Int((duration / .milliseconds(1)).rounded()) }
}
