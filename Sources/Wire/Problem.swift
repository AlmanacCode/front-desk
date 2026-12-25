// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// The one error shape, everywhere: an RFC 9457 problem. Clients read `type`, never `detail`.
public struct Problem: Error, Sendable, Equatable, Codable {
    public let type: ProblemType
    /// Fixed per type.
    public let title: String
    /// Plain words for the agent: what happened, whether anything ran, and one next step.
    public let detail: String
    public let category: Category
    public let effect: Effect
    /// Safe fields only (an app's bundle ID, a batch line number). Never app text.
    public let context: [String: JSONValue]
    /// Correlates this problem with the host's log, where engineering detail lives.
    public let instance: String

    /// `category` is given only for `internal_error`, whose category says whether an action may
    /// have run; every other type has one fixed category.
    public init(
        _ type: ProblemType,
        detail: String,
        effect: Effect = .none,
        category: Category? = nil,
        context: [String: JSONValue] = [:],
        instance: String = "urn:uuid:\(UUID().uuidString.lowercased())"
    ) {
        self.type = type
        self.title = type.title
        self.detail = detail
        self.category = category ?? type.category
        self.effect = effect
        var context = context
        if type == .internalError, context["reason"]?.stringValue == nil {
            context["reason"] = .string("unexpected_error")
        }
        self.context = context
        self.instance = instance
    }

    public static var screenAccessOff: Problem {
        Problem(
            .screenAccessOff,
            detail:
                "Screenshots and live view need screen access. Ask the user to choose Turn On Screen Access in the \(Product.name) menu."
        )
    }

    /// macOS keeps privacy switches only for an app at a stable path.
    public static func wrongLocation(_ bundle: URL) -> Problem {
        Problem(
            .wrongLocation,
            detail: "\(Product.name) is at \(InstalledApp.carrier(of: bundle).path). " + InstalledApp.moveInstruction)
    }

    public static func diskFull(effect: Effect = .none) -> Problem {
        Problem(
            .diskFull,
            detail: "The screenshot could not be saved. Free up disk space before taking another screenshot.",
            effect: effect)
    }

    public static func interruptedBySleep(effect: Effect = .none) -> Problem {
        let uncertain = effect == .unknown
        return Problem(
            uncertain ? .outcomeUnknown : .deadlineReached,
            detail: uncertain
                ? "The Mac went to sleep during the command. Check `computer state` before repeating it."
                : "The Mac went to sleep during the call. Run the command again.",
            effect: effect)
    }

    /// The process exit status the CLI uses for this problem. The 64–77 values are BSD's
    /// sysexits.h codes, so scripts can tell "fix the command" from "try again later".
    public var exitStatus: Int32 {
        if type == .userStopped { return 81 }
        switch category {
        case .invalid: return 64
        case .unavailable: return 69
        case .transient: return 75
        case .needsAuth: return 77
        case .conflict: return 80
        case .outcomeUnknown: return 82
        }
    }

    public enum Category: String, Sendable, Codable {
        case transient
        case needsAuth = "needs_auth"
        case invalid
        case conflict
        case unavailable
        case outcomeUnknown = "outcome_unknown"
    }

    public enum Effect: String, Sendable, Codable {
        case none
        case applied
        case partial
        case unknown
    }
}

/// Problem types are public API: a rename is a breaking change. The name is `<noun>_<state>`; on
/// the wire `type` is the URI of its row in `docs/problems.md` (RFC 9457 section 3.1.1), while the CLI's
/// `[name]` and code mode's `e.type` use the bare name.
public enum ProblemType: String, Sendable, Codable, CaseIterable {
    case computerNotRunning = "computer_not_running"
    case computerUpdating = "computer_updating"
    case diskFull = "disk_full"
    case versionMismatch = "version_mismatch"
    case sandboxBlocked = "sandbox_blocked"
    case fileChanged = "file_changed"
    case fileExists = "file_exists"
    case invalidCommand = "invalid_command"
    case userStopped = "user_stopped"
    case userActing = "user_acting"
    case appChanged = "app_changed"
    case windowInUse = "window_in_use"
    case appProtected = "app_protected"
    case inputBlocked = "input_blocked"
    case screenLocked = "screen_locked"
    case appNotFound = "app_not_found"
    case appNeedsOpen = "app_needs_open"
    case appAmbiguous = "app_ambiguous"
    case appNotChosen = "app_not_chosen"
    case appQuit = "app_quit"
    case appNotResponding = "app_not_responding"
    case windowNotOpen = "window_not_open"
    case windowNotFound = "window_not_found"
    case windowNotVisible = "window_not_visible"
    case windowInStageManagerStrip = "window_in_stage_manager_strip"
    case screenshotContextMissing = "screenshot_context_missing"
    case screenshotTitleRedacted = "screenshot_title_redacted"
    case needsFront = "needs_front"
    case elementGone = "element_gone"
    case elementCovered = "element_covered"
    case elementUnknown = "element_unknown"
    case elementNotSettable = "element_not_settable"
    case actionNotFound = "action_not_found"
    case textNotFound = "text_not_found"
    case menuNotFound = "menu_not_found"
    case setupInProgress = "setup_in_progress"
    case setupDeclined = "setup_declined"
    case screenAccessOff = "screen_access_off"
    case screenshotStale = "screenshot_stale"
    case permissionMissing = "permission_missing"
    case wrongLocation = "wrong_location"
    case anotherCopyRunning = "another_copy_running"
    case keyboardReturned = "keyboard_returned"
    case waitingForPerson = "waiting_for_person"
    case declinedByPerson = "declined_by_person"
    case askExpired = "ask_expired"
    case deadlineReached = "deadline_reached"
    case scriptError = "script_error"
    case scriptReset = "script_reset"
    case outcomeUnknown = "outcome_unknown"
    case internalError = "internal_error"

    public var title: String {
        switch self {
        case .computerNotRunning: "\(Product.name) is not running"
        case .computerUpdating: "\(Product.name) is updating"
        case .diskFull: "There is not enough disk space"
        case .versionMismatch: "\(Product.name) needs to restart"
        case .sandboxBlocked: "The shell's sandbox blocked the connection"
        case .fileChanged: "The file has changed"
        case .fileExists: "A file already exists there"
        case .invalidCommand: "The command is not valid"
        case .userStopped: "The user stopped you"
        case .userActing: "The user is using the app"
        case .appChanged: "The app changed since your last output"
        case .windowInUse: "Another agent is using the window"
        case .appProtected: "Agents are kept out of the app"
        case .inputBlocked: "Typing is blocked"
        case .screenLocked: "The Mac is locked"
        case .appNotFound: "No such app"
        case .appNeedsOpen: "The user needs to open the app once"
        case .appAmbiguous: "Several apps have that name"
        case .appNotChosen: "No app is chosen yet"
        case .appQuit: "The app quit"
        case .appNotResponding: "The app is not responding"
        case .windowNotOpen: "The app has no open window"
        case .windowNotFound: "No window has that title"
        case .windowNotVisible: "The window is not visible"
        case .windowInStageManagerStrip: "The window is in the Stage Manager strip"
        case .screenshotContextMissing: "A new screenshot is needed"
        case .screenshotTitleRedacted: "The window title contains private information"
        case .needsFront: "The app must be in front"
        case .elementGone: "The element no longer exists"
        case .elementCovered: "A sheet or dialog covers the element"
        case .elementUnknown: "No element has that ID"
        case .elementNotSettable: "The element cannot take a value"
        case .actionNotFound: "The element has no such action"
        case .textNotFound: "The text is not in the element"
        case .menuNotFound: "No menu item has that path"
        case .setupInProgress: "\(Product.name) setup is incomplete"
        case .setupDeclined: "The user chose not to set up \(Product.name)"
        case .permissionMissing: "A switch was turned off"
        case .wrongLocation: "\(Product.name) is not in Applications"
        case .anotherCopyRunning: "Another copy of \(Product.name) is running"
        case .screenAccessOff: "Screen access is off"
        case .screenshotStale: "The screenshot needs refreshing"
        case .keyboardReturned: "The user's keyboard was given back"
        case .waitingForPerson: "The person has been asked"
        case .declinedByPerson: "The person said not now"
        case .askExpired: "The ask ended unanswered"
        case .deadlineReached: "The shell's time limit came first"
        case .scriptError: "Your code threw an error"
        case .scriptReset: "Your code was ended"
        case .outcomeUnknown: "The command may have run"
        case .internalError: "\(Product.name) hit an internal error"
        }
    }

    public var category: Problem.Category {
        switch self {
        case .computerNotRunning, .versionMismatch, .screenLocked, .appQuit, .appNotResponding, .windowNotOpen,
            .windowNotVisible, .screenshotTitleRedacted, .diskFull, .askExpired:
            .unavailable
        case .sandboxBlocked, .userStopped, .inputBlocked, .permissionMissing, .screenAccessOff, .setupDeclined,
            .needsFront, .windowInStageManagerStrip, .appNeedsOpen, .declinedByPerson, .wrongLocation,
            .anotherCopyRunning:
            .needsAuth
        case .invalidCommand, .appProtected, .appNotFound, .appAmbiguous, .appNotChosen, .windowNotFound,
            .elementUnknown, .screenshotContextMissing,
            .elementNotSettable, .actionNotFound, .textNotFound, .menuNotFound:
            .invalid
        case .scriptError, .scriptReset: .invalid
        case .userActing, .deadlineReached, .setupInProgress, .computerUpdating, .waitingForPerson: .transient
        case .fileChanged, .fileExists, .appChanged, .windowInUse, .elementGone, .elementCovered, .screenshotStale:
            .conflict
        case .outcomeUnknown, .internalError, .keyboardReturned: .outcomeUnknown
        }
    }
}

extension ProblemType {
    /// The page every type is documented on; each type is an anchor in it.
    public static let documentation = "https://github.com/AlmanacCode/front-desk/blob/main/docs/problems.md#"

    public var uri: String { Self.documentation + rawValue }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let uri = try container.decode(String.self)
        guard uri.hasPrefix(Self.documentation),
            let type = ProblemType(rawValue: String(uri.dropFirst(Self.documentation.count)))
        else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown problem type \(uri)")
        }
        self = type
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(uri)
    }
}
