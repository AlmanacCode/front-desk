// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Asks the host what is missing. Answered even when setup is unfinished.
public struct DoctorRequest: Sendable, Equatable, Codable {
    public let deadline: Deadline

    public let commandOnPath: String?

    public init(deadline: Deadline, commandOnPath: String? = nil) {
        self.deadline = deadline
        self.commandOnPath = commandOnPath
    }
}

/// What the host found. `output` is the host's plain-words rendering, so the CLI and the menu's
/// "Copy a report" print the same text.
public struct DoctorReport: Sendable, Equatable, Codable {
    public let host: Software
    public let bundleID: String
    public let macOS: String
    public let permissions: [PermissionStatus]
    public let engine: EngineStatus
    public let safety: SafetyStatus
    public let output: String
    public let setupBlocked: Bool?

    public init(
        host: Software,
        bundleID: String,
        macOS: String,
        permissions: [PermissionStatus],
        engine: EngineStatus,
        safety: SafetyStatus,
        output: String,
        setupBlocked: Bool? = nil
    ) {
        self.host = host
        self.bundleID = bundleID
        self.macOS = macOS
        self.permissions = permissions
        self.engine = engine
        self.safety = safety
        self.output = output
        self.setupBlocked = setupBlocked
    }

    /// True when agents can use apps now, with the user able to take over and stop them. A
    /// blocked keyboard is not counted: it stops typing only, and only while it lasts.
    public var isReady: Bool {
        setupBlocked != true && Self.isReady(permissions: permissions, engine: engine, safety: safety)
    }

    public static func isReady(permissions: [PermissionStatus], engine: EngineStatus, safety: SafetyStatus) -> Bool {
        permissions.contains { $0.permission == .accessibility && $0.granted } && engine.state == .ready
            && safety.activity == .ready
            && safety.screen == .unlocked
    }
}

/// What keeps the user in charge while agents work.
public struct SafetyStatus: Sendable, Equatable, Codable {
    /// Whether ⌃⌘⎋ is registered. Stop in the menu works either way.
    public let stopShortcut: StopShortcutState
    /// Whether the host notices the user clicking, scrolling and typing, so agents wait for them.
    public let activity: UserActivityState
    /// Whether secure keyboard entry is on (a password field, a terminal's secure mode): agents
    /// cannot type while it lasts.
    public let secureInput: Bool
    /// The app that turned it on, when macOS names one.
    public let secureInputHolder: String?
    public let screen: ScreenState
    /// Where the user's key presses go, and whether Front Desk can tell.
    public let keyboard: KeyboardState
    /// Completed shared-panel focus transfers attributed to watched background apps since launch.
    /// Absence means none confirmed. It does not guarantee that focus never moved.
    public let panelFocus: PanelFocusSummary?
    /// Whether Front Desk is keeping the display on now, as it does while an agent works in an app,
    /// so an unattended Mac does not lock part way through a task.
    public let displayAwake: Bool

    public init(
        stopShortcut: StopShortcutState, activity: UserActivityState, secureInput: Bool, secureInputHolder: String?,
        screen: ScreenState, keyboard: KeyboardState, displayAwake: Bool, panelFocus: PanelFocusSummary? = nil
    ) {
        self.stopShortcut = stopShortcut
        self.activity = activity
        self.secureInput = secureInput
        self.secureInputHolder = secureInputHolder
        self.screen = screen
        self.keyboard = keyboard
        self.panelFocus = panelFocus
        self.displayAwake = displayAwake
    }
}

/// Durations between window-server notifications, independent of the current keyboard state.
public struct PanelFocusSummary: Sendable, Equatable, Codable {
    public let count: Int
    public let lastMilliseconds: Int
    public let longestMilliseconds: Int

    public init(count: Int, lastMilliseconds: Int, longestMilliseconds: Int) {
        self.count = count
        self.lastMilliseconds = lastMilliseconds
        self.longestMilliseconds = longestMilliseconds
    }
}

/// Where the user's key presses go, as Front Desk reads it around every input.
public enum KeyboardState: String, Sendable, Equatable, Codable {
    /// With the app in front.
    case yours
    /// With a window other than the app in front: a panel or launcher the user opened, or one
    /// Front Desk could not take back.
    case elsewhere
    /// macOS does not say which process gets key presses, so only the app in front and
    /// Accessibility's focus are checked.
    case partlyWatched = "partly_watched"
}

public enum StopShortcutState: String, Sendable, Equatable, Codable {
    case ready
    /// Another app registered the same shortcut first.
    case taken
}

public enum UserActivityState: String, Sendable, Equatable, Codable {
    case ready
    /// Watching started and its key-press check has not answered yet.
    case checking
    /// macOS lets the host notice input only with the Accessibility switch on.
    case needsSwitch = "needs_switch"
    /// Watching started, but macOS delivered no key presses to it, so typing would go unnoticed.
    case noKeyPresses = "no_key_presses"
}

/// Whether this Mac user's screen is available to agents.
public enum ScreenState: String, Sendable, Equatable, Codable {
    case unlocked
    case locked
    /// Another user is on the screen (fast user switching): input to this user's apps goes nowhere.
    case otherUser = "other_user"
}

public struct PermissionStatus: Sendable, Equatable, Codable {
    public let permission: Permission
    public let granted: Bool

    public init(permission: Permission, granted: Bool) {
        self.permission = permission
        self.granted = granted
    }
}

/// The macOS privacy switches the host needs. The person sees them named by benefit.
public enum Permission: String, Sendable, Equatable, Codable, CaseIterable {
    case accessibility
    case screenRecording = "screen_recording"
}

/// Whether the host's reading-and-input child answers, and whether macOS counts it as part of
/// Front Desk (so the user's switches apply to it).
public struct EngineStatus: Sendable, Equatable, Codable {
    public let state: State
    /// The upstream release, when the child answered.
    public let version: String?
    /// The upstream source commit, when the child reported one.
    public let commit: String?

    public init(state: State, version: String? = nil, commit: String? = nil) {
        self.state = state
        self.version = version
        self.commit = commit
    }

    public enum State: String, Sendable, Equatable, Codable {
        case ready
        /// It answers, but macOS attributes it to another app, so our switches do not apply.
        case attributedElsewhere = "attributed_elsewhere"
        /// It did not start or did not answer within its deadline.
        case unavailable
    }
}
