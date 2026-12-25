// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation
public import Wire

/// The reading-and-input layer: a child process the host starts and talks to. A protocol because
/// that process is a boundary we do not own; its conformers are the adapter in the `Engine`
/// module and the tests' fake. Every call takes a deadline; reads and actions take the
/// engine session, whose name the agent cursor shows while it glides to each target before the input.
public protocol Engine: Sendable {
    /// Its version, and whether macOS attributes it to the host. Starts it if it is not running.
    func health(deadline: Deadline) async throws(EngineError) -> EngineHealth

    /// Running apps first, then installed ones.
    func apps(deadline: Deadline) async throws(EngineError) -> [App]

    /// An app's windows, including minimised and off-screen ones.
    func windows(of pid: Int32, deadline: Deadline) async throws(EngineError) -> [WindowListing]

    /// The window's elements. Pass nil to walk each list without a child limit.
    func read(
        _ window: Window, session: EngineSession, maxChildren: Int?, deadline: Deadline
    ) async throws(EngineError) -> WindowRead

    /// A JPEG of the window at `file`, its longest side at most `longestSide` pixels.
    func screenshot(
        _ window: Window, session: EngineSession, file: URL, longestSide: Int, deadline: Deadline
    ) async throws(EngineError) -> ScreenshotFile

    /// One input, to the app where it is. Never brings an app forward: an input the app takes only
    /// in front is refused with `.needsForeground`, with nothing sent.
    func perform(
        _ input: EngineInput, to destination: Destination, session: EngineSession, deadline: Deadline
    ) async throws(EngineError)

    /// Gives the person's app the keyboard back: makes `window` (its focused window) key again
    /// without raising its other windows.
    func giveKeyboardBack(to pid: Int32, window: Int?, deadline: Deadline) async throws(EngineError)

    /// Ends every call in flight now, with `EngineError.cancelled`, and the child with them: a call
    /// still running could otherwise send input after the person took the Mac back. Returns
    /// whether any call was in flight. The next call starts a new child.
    func cancelInFlight() async -> Bool

    /// Shows the agent cursor for a session, wearing its name tag.
    func startCursor(_ session: EngineSession, deadline: Deadline) async throws(EngineError)

    /// Hides a session's agent cursor and forgets the session's engine state.
    func endCursor(_ session: EngineSession) async

    /// Ends the running child, for a host that is quitting.
    func shutdown() async
}

/// Where an input goes: one window, or an app with no window open. An app without a window still
/// has its menu bar, and the shortcuts of its menu items run through it, so `menu` and a key
/// combination reach it (File > New opens the window everything else needs).
public enum Destination: Sendable, Hashable {
    case window(Window)
    case app(Int32)

    /// The process the input goes to.
    public var pid: Int32 {
        switch self {
        case .window(let window): window.pid
        case .app(let pid): pid
        }
    }

    public var window: Window? {
        guard case .window(let window) = self else { return nil }
        return window
    }
}

/// A window as the window server lists it.
public struct WindowListing: Sendable, Equatable {
    public let window: Window
    /// Higher is nearer the front; nil when the window server does not say.
    public let zIndex: Int?
    public let onScreen: Bool

    public init(window: Window, zIndex: Int?, onScreen: Bool) {
        self.window = window
        self.zIndex = zIndex
        self.onScreen = onScreen
    }
}

/// One input to an app.
public enum EngineInput: Sendable, Equatable {
    /// Runs one of the element's named actions.
    case press(ElementLocator, action: String)
    /// A click on the element: a press, a right click (its menu), a double click (open), or a click
    /// with modifiers held.
    case clickElement(ElementLocator, Click)
    /// A pointer click at a pixel of the window's latest screenshot.
    case clickPoint(ScreenshotPoint, Click)
    case setValue(ElementLocator, String)
    /// Key presses that type `text` into the focused element.
    case type(String)
    case typeAt(ElementLocator, String)
    /// Text inserted exactly at the focused element's caret by Accessibility: no key press, no
    /// clipboard, no change of key window. Background only; an app that does not take it refuses.
    case insert(String)
    case key(KeyChord)
    case keyAt(ElementLocator, KeyChord)
    case scroll(InputTarget, ScrollDirection, pages: Int)
    case drag(from: ScreenshotPoint, to: ScreenshotPoint)
    case select(ElementLocator, text: String, Selection)
    case menu([String])
}

extension EngineInput {
    /// Menu commands and shortcuts can affect siblings even when a window supplies their context.
    public var requiresWholeApp: Bool {
        switch self {
        case .menu: true
        case .key(let chord), .keyAt(_, let chord):
            chord.modifiers.contains(.command) || chord.modifiers.contains(.control)
        default: false
        }
    }

    /// Native menus conventionally mark commands requiring more input with an ellipsis.
    /// Open, Save (including a new document) and Print can also summon a panel by shortcut.
    var mayOpenDialog: Bool {
        switch self {
        case .menu(let path):
            guard let item = path.last else { return false }
            return item.hasSuffix("…") || item.hasSuffix("...") || item == "Save"
        case .key(let chord), .keyAt(_, let chord):
            return chord.modifiers.contains(.command)
                && [.character("o"), .character("s"), .character("p")].contains(chord.key)
        default: return false
        }
    }

    /// Does the input use the app's single keyboard responder? AX insert does not post keys.
    public var usesAppKeyboard: Bool {
        switch self {
        case .type, .typeAt, .key, .keyAt: true
        default: false
        }
    }

    /// Whether the input works only with its app in front, so it is refused before anything is
    /// sent: a click with a key held needs the live modifier state, which macOS gives only the app
    /// in front.
    public var needsFront: Bool {
        switch self {
        case .clickElement(_, let click), .clickPoint(_, let click): !click.modifiers.isEmpty
        default: false
        }
    }

    /// Whether the input is a point in the window's screenshot: a click, scroll or drag by pixels.
    public var isPixel: Bool {
        switch self {
        case .clickPoint, .scroll(.point, _, _), .drag: true
        default: false
        }
    }

    /// Whether the input reaches an app with no window open: a menu item, or a key combination,
    /// which runs the menu item it is the shortcut of. Everything else goes into a window.
    public var reachesAppWithoutWindow: Bool {
        switch self {
        case .menu: true
        case .key(let chord): !chord.modifiers.isEmpty
        default: false
        }
    }

    /// Whether the input reaches a hidden app's window: an element's own action, a value or a
    /// selection, through Accessibility. Keys, text, menus and pointer input would have to show
    /// the app first.
    public var reachesHiddenApp: Bool {
        switch self {
        case .press, .setValue, .select: true
        case .clickElement(_, let click): click.modifiers.isEmpty && click.button != .middle
        case .scroll(.element, _, _): true
        default: false
        }
    }

    var writesTextOrKeys: Bool {
        if case .setValue = self { return true }
        return reachesKeyboardFocus
    }

    /// Whether the input relies on keyboard focus, including when it names a field to focus.
    public var reachesKeyboardFocus: Bool {
        switch self {
        case .type, .typeAt, .insert, .key, .keyAt: true
        default: false
        }
    }
}

public enum InputTarget: Sendable, Equatable {
    case element(ElementLocator)
    case point(ScreenshotPoint)
}
