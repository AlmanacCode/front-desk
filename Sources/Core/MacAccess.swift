// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Wire

/// What the host itself reads and does on the Mac during a call, beside the engine: the focus and
/// selection of an app, the wait for its interface to settle after an action, the person's
/// keyboard and clipboard, and opening apps. Front Desk never borrows the clipboard; it only puts the
/// person's back when an app the agent used wrote it.
/// The host fills it with its own Accessibility and AppKit code; tests fill it with fixed answers.
public struct MacAccess: Sendable {
    /// The app's focused element and the user's selection, read at the moment of an output.
    public var focus: @Sendable (_ window: Window) async -> FocusReading
    /// The app's focused window (its key window, even in the background), to know which window an
    /// action left in front.
    public var focusedWindow: @Sendable (_ pid: Int32) async -> Int?
    /// The app-modal dialog the app shows (an alert, an Open panel run on its own), by window number:
    /// until it is answered, the app's other windows take no input.
    public var modalWindow: @Sendable (_ pid: Int32) async -> Int?
    /// Starts noticing the app's interface changes; the returned wait ends once the app has been
    /// quiet for `Timing.settleQuiet`, or at `Timing.settleCap`, or at the deadline.
    public var watchSettle: @Sendable (_ pid: Int32) async throws(EngineError) -> SettleWait
    /// Where the person's keyboard is, and giving it back.
    public var keyboard: Keyboard
    /// The person's clipboard, kept and put back around an input that copies.
    public var clipboard: Clipboard
    /// Whether the screen can be used and typing reaches apps.
    public var screenProblem: @Sendable () async -> Problem?
    public var macState: @Sendable () -> MacState
    /// The user's last click, scroll or key press in the app with this pid, as the activity tap saw
    /// it; never Front Desk's own input.
    public var lastUserInput: @Sendable (_ pid: Int32) -> UserInput?
    /// When available the activity witness distinguishes input to sibling windows.
    public var lastUserInputInWindow: (@Sendable (_ window: Window) -> UserInput?)?
    public var frontmostApp: @Sendable () -> Int32?
    /// The user's last click, scroll or key press in any app, never Front Desk's own.
    public var lastUserInputAnywhere: @Sendable () -> UserInput?
    /// How long since the Mac's hardware last sent input (mouse, trackpad, keyboard), from before
    /// Front Desk started too. Events other processes post at the hardware level count here, so
    /// it only stands in for `lastUserInputAnywhere` before the activity tap has seen any input.
    public var personIdle: @Sendable () -> Duration?
    /// The app's windows as Accessibility reads them: titles, and which window each sheet belongs
    /// to.
    public var windows: @Sendable (_ pid: Int32) async -> AccessibilityWindows

    /// Whether WindowServer still knows this exact window. Nil means it could not answer.
    public var windowExists: @Sendable (_ window: Window) -> Bool?
    /// The ordinary windows WindowServer currently draws for this app.
    public var onScreenWindows: @Sendable (_ pid: Int32) -> Set<Int>

    /// The bundle path macOS still needs the person to open once, if any.
    public var unapprovedLaunchPath: @Sendable (_ app: App) async -> String?

    /// Ordinary apps already running, without searching installed bundles.
    public var runningApps: @Sendable () async -> [App]

    /// Opens an installed app behind the person's app and returns it running. Only the host opens
    /// apps, and only this way: activation off, not hidden (an app opened hidden shows itself and
    /// takes the front when it activates), so an app that does not bring itself forward never does.
    public var launch: @Sendable (_ app: App) async throws(EngineError) -> App
    /// Whether the app brings itself to the front when it opens, whatever opened it: it is built
    /// so (an app built on Chromium shows a new window that way), or Front Desk saw it do so. Such an
    /// app is never opened by Front Desk; the person opens it.
    public var opensInFront: @Sendable (_ app: App) async -> Bool

    /// Opens a web page in a new window of the person's Chrome through Front Desk's Chrome
    /// extension. The window does not take the focus, so the person's app stays in front (with
    /// Stage Manager on and Chrome behind, it waits in the strip). `vet` sees Chrome before anything
    /// is asked of it and may refuse. Returns Chrome and the new window's number. Throws
    /// `CallError.chromeExtensionMissing`, `.pageRefused`, `.pageUnanswered` or `.pageWindowMissing`.
    public var openPage:
        @Sendable (_ url: String, _ vet: @Sendable (App) async throws -> Void) async throws -> (
            app: App, window: Int
        )

    /// The current identity of a window owner or app process, supplied by the host.
    public var runningApp: @Sendable (_ pid: Int32) async -> App?
    /// Whether the app is hidden (⌘H, or opened hidden). Its windows are still there to read
    /// and to act on by their elements; showing it is the user's alone.
    public var isHidden: @Sendable (_ pid: Int32) async -> Bool
    /// Why a point in the window's screenshot would not reach the window where it is drawn, or nil
    /// when it would: Stage Manager shows it only as a picture in its strip, or it is not on screen
    /// (another desktop).
    public var pointsMiss: @Sendable (_ window: Window) async -> PointsMiss?

    public init(
        focus: @escaping @Sendable (Window) async -> FocusReading,
        focusedWindow: @escaping @Sendable (Int32) async -> Int?,
        watchSettle: @escaping @Sendable (Int32) async throws(EngineError) -> SettleWait,
        keyboard: Keyboard,
        macState: @escaping @Sendable () -> MacState,
        lastUserInput: @escaping @Sendable (Int32) -> UserInput?,
        lastUserInputAnywhere: @escaping @Sendable () -> UserInput?,
        windows: @escaping @Sendable (Int32) async -> AccessibilityWindows,
        runningApps: @escaping @Sendable () async -> [App] = { [] },
        launch: @escaping @Sendable (App) async throws(EngineError) -> App = { _ throws(EngineError) in
            throw .refused(.appNotFound)
        },
        opensInFront: @escaping @Sendable (App) async -> Bool = { _ in false },
        openPage: @escaping @Sendable (String, @Sendable (App) async throws -> Void) async throws -> (
            app: App, window: Int
        ) = { _, _ in throw CallError.chromeExtensionMissing },
        runningApp: @escaping @Sendable (Int32) async -> App? = { _ in nil },
        isHidden: @escaping @Sendable (Int32) async -> Bool = { _ in false },
        pointsMiss: @escaping @Sendable (Window) async -> PointsMiss? = { _ in nil },
        modalWindow: @escaping @Sendable (Int32) async -> Int? = { _ in nil },
        windowExists: @escaping @Sendable (Window) -> Bool? = { _ in false },
        onScreenWindows: @escaping @Sendable (Int32) -> Set<Int> = { _ in [] },
        screenProblem: @escaping @Sendable () async -> Problem? = { nil },
        clipboard: Clipboard = .untouched,
        personIdle: @escaping @Sendable () -> Duration? = { nil },
        unapprovedLaunchPath: @escaping @Sendable (App) async -> String? = { _ in nil },
        lastUserInputInWindow: (@Sendable (Window) -> UserInput?)? = nil,
        frontmostApp: @escaping @Sendable () -> Int32? = { nil }
    ) {
        self.unapprovedLaunchPath = unapprovedLaunchPath
        self.focus = focus
        self.focusedWindow = focusedWindow
        self.watchSettle = watchSettle
        self.keyboard = keyboard
        self.clipboard = clipboard
        self.macState = macState
        self.screenProblem = screenProblem
        self.lastUserInput = lastUserInput
        self.lastUserInputInWindow = lastUserInputInWindow
        self.frontmostApp = frontmostApp
        self.lastUserInputAnywhere = lastUserInputAnywhere
        self.windows = windows
        self.runningApps = runningApps
        self.launch = launch
        self.opensInFront = opensInFront
        self.openPage = openPage
        self.runningApp = runningApp
        self.isHidden = isHidden
        self.pointsMiss = pointsMiss
        self.modalWindow = modalWindow
        self.windowExists = windowExists
        self.onScreenWindows = onScreenWindows
        self.personIdle = personIdle
    }

}

/// An app's windows as Accessibility sees them, by window server number.
public struct AccessibilityWindows: Sendable, Equatable {
    /// Each window's title. macOS gives the window server's titles to other processes only with
    /// Screen Recording on.
    public var titles: [Int: String]
    /// The window each sheet is attached to. The window server lists a sheet (a Save sheet, a
    /// "keep this document?" sheet) as a window of its own, but it belongs to its owner: its
    /// elements are part of the owner's tree.
    public var owners: [Int: Int]
    /// Every window Accessibility lists, titled or not. The window server also lists an app's
    /// helper windows (a caret indicator, a hidden "Window"), which are no window of the app's.
    /// Empty when Accessibility listed none.
    public var windows: Set<Int>
    /// Each window's own frame. With Stage Manager on, the window server lists a window in its
    /// strip at the size of its small picture there; Accessibility keeps the window's own.
    public var frames: [Int: Rect]

    public init(
        titles: [Int: String] = [:], owners: [Int: Int] = [:], windows: Set<Int> = [], frames: [Int: Rect] = [:]
    ) {
        self.titles = titles
        self.owners = owners
        self.windows = windows
        self.frames = frames
    }
}

public struct SettleWait: Sendable {
    public let wait: @Sendable (_ deadline: Deadline) async -> Void

    public init(wait: @escaping @Sendable (Deadline) async -> Void) {
        self.wait = wait
    }
}

/// Why pixel input cannot reach a window faithfully.
public enum PointsMiss: Sendable, Equatable {
    /// Stage Manager draws the window as a small picture at the side of the screen.
    case stageStrip
    /// The window is not on screen: on another desktop.
    case notOnScreen
    case minimized
    case unresolved
}
