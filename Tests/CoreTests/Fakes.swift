// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire
import os

@testable import Core

/// An engine with Notes running, whose window shows a text area, and Keychain Access installed.
/// Inputs are recorded; a set changes the text area's value, so outputs show what changed.
actor ScriptedEngine: Engine {
    let notes = App(pid: 7, name: "Notes", bundleID: "com.apple.Notes", path: "/System/Applications/Notes.app")
    let keychain = App(
        pid: App.notRunning, name: "Keychain Access", bundleID: "com.apple.keychainaccess",
        path: "/System/Applications/Utilities/Keychain Access.app")
    let window = Window(pid: 7, number: 70, title: "Notes", frame: Rect(x: 0, y: 0, width: 800, height: 600))
    var value = "Milk"
    /// The static text under the text area, which the app can change by itself.
    var label = "Shopping"
    /// The window's frame as its own element reports it.
    var frame: Rect?

    /// The person typed into the text area: its value changed with no input from an agent.
    func personTyped(_ text: String) { value = text }
    /// The app changed by itself, as a timer or a new message would.
    func labelChanges(to text: String) { label = text }
    func moving(to frame: Rect) { self.frame = frame }
    private var pendingSheet: (index: Int, element: Element)?
    private var sheet: Element?

    func showingSheet(onInput index: Int, _ element: Element) { pendingSheet = (index, element) }
    /// A password field in the window, as a sign-in page shows one; false takes it away again.
    var password = false
    private var passwordFocused = false
    func showingPassword(_ shown: Bool, focused: Bool = false) {
        password = shown
        passwordFocused = shown && focused
    }
    /// Every input that reached the app.
    var inputs: [EngineInput] = []
    /// The window server's titles; nil leaves the window's own.
    var listedTitle: String?
    private var observedTitle: String?
    private var nextTitle: String?
    private var deferredTitle: String?
    private var deferTitleOnInput = false
    var windowReads = 0
    var treeReads = 0
    private var partialAfter: Int?

    func returningPartialReads(afterInputs count: Int) { partialAfter = count }
    var lastReadBudget = Duration.zero
    var launched: [App] = []
    var cursors: [String] = []
    /// The input that fails, by its position among the inputs, and how.
    var failure: (index: Int, error: EngineError)?
    /// How every background input is refused, with nothing done, while set.
    var backgroundRefusal: EngineError.Refusal?
    var refusesInserts = false
    private var ignoresTyping = false

    func ignoringTyping() { ignoresTyping = true }
    /// Name tags whose cursor was ended: like the real engine, calls carrying one are refused until
    /// its cursor starts again.
    var ended: Set<String> = []
    /// Runs as the next input lands, then ends that input's cursor: the user pressing Stop while
    /// the action is in flight.
    var stopDuringNextInput: (@Sendable () -> Void)?

    func failing(at index: Int, with error: EngineError) { failure = (index, error) }
    /// Notes quit: like the adapter, every read, listing and input names the app gone.
    var quit = false
    var firstWindowAfterReads: Int?
    func drawingFirstWindow(afterReads reads: Int?) { firstWindowAfterReads = reads }
    var quitsOnNextInput = false
    func quitting() { quit = true }
    func quittingDuringNextInput() { quitsOnNextInput = true }
    private var readRefusal: EngineError.Refusal?
    func refusingReads(_ refusal: EngineError.Refusal) { readRefusal = refusal }

    func refusingBackground(_ refusal: EngineError.Refusal?) { backgroundRefusal = refusal }
    /// Refuses every Accessibility insert, like an app whose fields take text only as keys.
    func refusingInserts() { refusesInserts = true }

    func health(deadline: Deadline) async throws(EngineError) -> EngineHealth {
        EngineHealth(version: "test", commit: nil, attributedToHost: true)
    }

    /// More installed or running apps, after Notes and Keychain Access.
    var moreApps: [App] = []
    func adding(_ apps: [App]) { moreApps += apps }

    func apps(deadline: Deadline) async throws(EngineError) -> [App] { [notes, keychain] + moreApps }

    func windows(of pid: Int32, deadline: Deadline) async throws(EngineError) -> [WindowListing] {
        if quit { throw .refused(.appGone) }
        windowReads += 1
        // A launched app draws its first window only after a few looks.
        if let drawsAfter = firstWindowAfterReads, windowReads <= drawsAfter { return [] }
        let listed = listedTitle.map { Window(pid: window.pid, number: window.number, title: $0, frame: window.frame) }
        let main =
            mainClosed || mainUnlisted
            ? [] : [WindowListing(window: listed ?? window, zIndex: mainOffScreen ? nil : 1, onScreen: !mainOffScreen)]
        return main + others
    }

    /// Whether Notes's own window was closed (the user closed it): it is no longer listed, and
    /// reading it is refused as a closed window is.
    var mainClosed = false
    var mainUnlisted = false

    func omitMainFromListing() { mainUnlisted = true }
    /// Where each input went, in order.
    var destinations: [Destination] = []

    private var closedWindowRefusal: EngineError.Refusal = .windowGone
    func closingMain(refusal: EngineError.Refusal = .windowGone) {
        mainClosed = true
        closedWindowRefusal = refusal
    }

    /// Whether Notes's window is listed off screen, with no place in the stacking order, as a
    /// hidden app's windows are.
    var mainOffScreen = false

    func listingMainOffScreen() { mainOffScreen = true }

    /// The app's other windows, behind Notes's own.
    var others: [WindowListing] = []
    /// A window the next input opens, in front of the others.
    var opensOnNextInput: WindowListing?

    private var scheduledWindows: [Int: [WindowListing]] = [:]
    private var windowRoots: [Window: Element] = [:]

    func opening(_ window: WindowListing, onInput index: Int, root: Element) {
        scheduledWindows[index, default: []].append(window)
        windowRoots[window.window] = root
    }

    func listingAlso(_ windows: [WindowListing]) { others = windows }
    func opening(_ window: WindowListing) { opensOnNextInput = window }

    func listing(title: String) { listedTitle = title }
    func changingTitleOnNextInput(to title: String, afterFirstRead: Bool = false) {
        nextTitle = title
        deferTitleOnInput = afterFirstRead
    }

    /// Stands in for the host opening an app (`MacAccess.launch`): records it and returns Notes running.
    func open(_ app: App) -> App {
        launched.append(app)
        return notes
    }

    func read(_ window: Window, nameTag: String, deadline: Deadline) async throws(EngineError) -> WindowRead {
        treeReads += 1
        if let readRefusal { throw .refused(readRefusal) }
        lastReadBudget = deadline.remaining
        if ended.contains(nameTag) { throw .refused(.sessionEnded) }
        if quit { throw .refused(.appGone) }
        if mainClosed, window.number == self.window.number { throw .refused(closedWindowRefusal) }
        let body = Element(
            role: "AXTextArea", identity: ElementIdentity("body"), locator: ElementLocator("body"),
            roleDescription: "text entry area", value: value, settable: true, focused: !passwordFocused)
        let done = Element(
            role: "AXButton", identity: ElementIdentity("done"), locator: ElementLocator("done"),
            roleDescription: "button", title: "Done")
        let label = Element(
            role: "AXStaticText", identity: ElementIdentity("label"), roleDescription: "text", value: label)
        let root = Element(
            role: "AXWindow", identity: ElementIdentity("window"), locator: ElementLocator("window"),
            roleDescription: "standard window", title: "Notes", actions: ["AXRaise"], frame: frame,
            children: [body, done, label] + [sheet].compactMap { $0 }
                + (password
                    ? [
                        Element(
                            role: "AXTextField", identity: ElementIdentity("password"),
                            locator: ElementLocator("password"), subrole: "AXSecureTextField",
                            roleDescription: "secure text field", description: "Password", settable: true,
                            focused: passwordFocused)
                    ] : []))
        // Another window of the app reads as a plain window of its own.
        guard window.number == self.window.number else {
            // A window that closed is refused, as the real engine refuses it.
            guard others.contains(where: { $0.window.number == window.number }) else { throw .refused(.windowGone) }
            let other = Element(
                role: "AXWindow", identity: ElementIdentity("window-\(window.number)"),
                roleDescription: "standard window",
                title: window.title)
            return WindowRead(window: window, appName: "Notes", roots: [windowRoots[window] ?? other], lineage: "one")
        }
        defer {
            if let deferredTitle {
                observedTitle = deferredTitle
                self.deferredTitle = nil
            }
        }
        let shown = observedTitle.map {
            Window(pid: window.pid, number: window.number, title: $0, frame: window.frame)
        }
        return WindowRead(
            window: shown ?? self.window, appName: "Notes", roots: [root], lineage: "one",
            complete: partialAfter.map { inputs.count < $0 } ?? true)
    }

    func screenshot(
        _ window: Window, nameTag: String, file: URL, longestSide: Int, deadline: Deadline
    ) async throws(EngineError) -> ScreenshotFile {
        ScreenshotFile(path: file.path(percentEncoded: false), width: longestSide, height: longestSide * 3 / 4)
    }

    func perform(
        _ input: EngineInput, to destination: Destination, nameTag: String, deadline: Deadline,
        connected: @escaping @Sendable () -> Bool
    ) async throws(EngineError) {
        if ended.contains(nameTag) { throw .refused(.sessionEnded) }
        if quit { throw .refused(.appGone) }
        if quitsOnNextInput {
            quitsOnNextInput = false
            quit = true
        }
        if let backgroundRefusal { throw .refused(backgroundRefusal) }
        if refusesInserts, case .insert = input { throw .refused(.needsForeground) }
        defer {
            inputs.append(input)
            destinations.append(destination)
        }
        // What happens while the input is under way (the keyboard moving, a Stop) comes before
        // the input's own failure, as it does in the engine.
        if let during = duringNextInput {
            duringNextInput = nil
            during()
        }
        if let pendingSheet, pendingSheet.index == inputs.count {
            sheet = pendingSheet.element
            self.pendingSheet = nil
        }
        let result = failure.flatMap { $0.index == inputs.count ? $0.error : nil }
        if let result, !result.needsObservation { throw result }
        if let nextTitle {
            if deferTitleOnInput {
                deferredTitle = nextTitle
            } else {
                observedTitle = nextTitle
            }
            self.nextTitle = nil
        }
        others += scheduledWindows.removeValue(forKey: inputs.count) ?? []
        if let opened = opensOnNextInput {
            opensOnNextInput = nil
            others.append(opened)
        }
        if case .setValue(_, let text) = input { value = text }
        if case .type(let text) = input, !ignoresTyping { value += text }
        if case .insert(let text) = input { value += text }
        if let result { throw result }
        if let stop = stopDuringNextInput {
            stopDuringNextInput = nil
            stop()
            ended.insert(nameTag)
        }
    }

    func stoppingDuringNextInput(_ stop: @escaping @Sendable () -> Void) { stopDuringNextInput = stop }

    /// The windows given the keyboard back, by app and window.
    var keyboardReturns: [(pid: Int32, window: Int?)] = []
    /// How many times the host ended the calls in flight.
    var cancels = 0
    /// Runs as the next input lands: the input takes the person's keyboard, the person presses a
    /// key meanwhile, and so on.
    var duringNextInput: (@Sendable () -> Void)?

    func during(_ body: @escaping @Sendable () -> Void) { duringNextInput = body }

    func giveKeyboardBack(to pid: Int32, window: Int?, deadline: Deadline) async throws(EngineError) {
        keyboardReturns.append((pid, window))
    }

    func cancelInFlight() async -> Bool {
        cancels += 1
        return true
    }

    func startCursor(nameTag: String, deadline: Deadline) async throws(EngineError) {
        cursors.append(nameTag)
        ended.remove(nameTag)
    }

    func endCursor(nameTag: String) async { ended.insert(nameTag) }

    func shutdown() async {}
}

/// A clock moved only by the call's own waits, so a wait of minutes runs in microseconds.
final class ManualClock: Sendable {
    let start = ContinuousClock.Instant.now
    private let offset = OSAllocatedUnfairLock(initialState: Duration.zero)

    var now: ContinuousClock.Instant { start + offset.withLock { $0 } }

    func advance(_ duration: Duration) { offset.withLock { $0 += duration } }

    var clock: CallClock {
        CallClock(now: { [self] in now }, sleep: { [self] in advance($0) })
    }
}

/// The user, as the activity tap sees them: the instants they pressed a key or clicked in an app.
final class FakeUser: Sendable {
    private struct State {
        var inputs: [Int32: [UserInput]] = [:]
    }

    private let state = OSAllocatedUnfairLock(initialState: State())
    let clock: ManualClock

    init(clock: ManualClock) {
        self.clock = clock
    }

    /// Key presses in `pid` at these instants.
    func types(in pid: Int32, at instants: [ContinuousClock.Instant]) {
        state.withLock { $0.inputs[pid, default: []] += instants.map { UserInput(at: $0, typing: true) } }
    }

    /// Clicks in `pid` at these instants.
    func clicks(in pid: Int32, at instants: [ContinuousClock.Instant]) {
        state.withLock { $0.inputs[pid, default: []] += instants.map { UserInput(at: $0, typing: false) } }
    }

    /// The latest input at or before the clock's now: the tap knows nothing of the future.
    func lastInput(_ pid: Int32) -> UserInput? {
        let now = clock.now
        return state.withLock { $0.inputs[pid]?.filter { $0.at <= now }.max { $0.at < $1.at } }
    }

    /// The latest input in any app.
    func lastInputAnywhere() -> UserInput? {
        let now = clock.now
        return state.withLock { $0.inputs.values.flatMap { $0 }.filter { $0.at <= now }.max { $0.at < $1.at } }
    }

    /// How long since the user's last press anywhere.
    var quietFor: Duration? { lastInputAnywhere().map { clock.now - $0.at } }

    var mac: MacAccess {
        var mac = MacAccess.calm()
        mac.lastUserInput = { [self] in lastInput($0) }
        mac.lastUserInputAnywhere = { [self] in lastInputAnywhere() }
        return mac
    }
}

extension MacAccess {
    /// A Mac with nothing focused, an unlocked screen and a user who does nothing.
    static func calm() -> MacAccess {
        MacAccess(
            focus: { _ in .none }, focusedWindow: { _ in nil }, watchSettle: { _, _, _ in SettleWait { _ in } },
            keyboard: FakeKeyboard().keyboard,
            macState: { MacState(screen: .unlocked, secureInput: .off) }, lastUserInput: { _ in nil },
            lastUserInputAnywhere: { nil },
            windows: { _ in AccessibilityWindows() })
    }
}
