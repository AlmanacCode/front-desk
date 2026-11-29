// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire
import os

@testable import Core

/// Which window an action's output shows. An app in the background keeps its focus where it was,
/// so the output follows the agent: the window it acted in, a window its action opened, or the
/// window a sheet it opened belongs to.
struct WindowFollowingTests {
    private let agent = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("claude:a")
    private let otherFrame = Rect(x: 900, y: 0, width: 400, height: 300)
    private var other: Window { Window(pid: 7, number: 71, title: "Untitled 3", frame: otherFrame) }

    private func call(_ lines: [BatchLine], engine: ScriptedEngine, sessions: Sessions, mac: MacAccess) -> Call {
        Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .claudeCode, deadline: Deadline(fromNow: .seconds(30)), lines: lines),
            engine: engine, sessions: sessions, mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")))
    }

    private func line(_ text: String, _ command: Command) -> BatchLine { BatchLine(text: text, command: command) }

    /// The app's focus is on its other window, as TextEdit's was when the agent pasted into a
    /// document behind it.
    private func focusElsewhere() -> MacAccess {
        var mac = MacAccess.calm()
        mac.focusedWindow = { _ in 71 }
        return mac
    }

    private func started(_ engine: ScriptedEngine, _ sessions: Sessions, _ mac: MacAccess) async {
        await engine.listingAlso([WindowListing(window: other, zIndex: 2, onScreen: true)])
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions, mac: mac).run()
        _ = await call([line("window Notes", .window(title: "Notes"))], engine: engine, sessions: sessions, mac: mac)
            .run()
    }

    @Test(arguments: [false, true])
    func onlyAClickIgnoresTitlesFromAlreadyKnownSiblingWindows(click: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = focusElsewhere()
        let scopes = OSAllocatedUnfairLock(initialState: [Set<Int>]())
        mac.watchSettle = { destination, siblings, _ in
            #expect(destination.window?.number == 70)
            scopes.withLock { $0.append(siblings) }
            return SettleWait { _ in }
        }
        await started(engine, sessions, mac)
        let command: Command =
            click ? .click(target: .element(id: ElementID(2)), options: Click()) : .set(id: ElementID(2), text: "Eggs")
        let reply = await call([line(command.line, command)], engine: engine, sessions: sessions, mac: mac).run()
        #expect(reply.problem == nil)
        #expect(scopes.withLock { $0 } == [click ? [71] : []])
    }

    @Test(arguments: [true, nil] as [Bool?])
    func anUnreachableWindowIsKeptUntilItsClosureIsConfirmed(exists: Bool?) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = focusElsewhere()
        await started(engine, sessions, mac)
        mac.windowExists = { _ in exists }
        await engine.closingMain(refusal: .notReachable)
        let reply = await call(
            [line("state", .state(full: false, screenshot: false))], engine: engine,
            sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem != nil)
        #expect(!reply.output.contains("Untitled 3"))
        #expect(await engine.inputs.isEmpty)
    }

    @Test func focusIsQueriedOnlyWhenItCanChooseBetweenWindows() async throws {
        let engine = ScriptedEngine()
        var mac = MacAccess.calm()
        let queries = OSAllocatedUnfairLock(initialState: 0)
        mac.focusedWindow = { _ in
            queries.withLock { $0 += 1 }
            return 71
        }
        let app = App(pid: 7, name: "Notes")
        let finder = AppFinder(engine: engine, mac: mac)
        let deadline = Deadline(fromNow: .seconds(5))
        #expect(try await finder.frontWindow(of: app, deadline: deadline)?.number == 70)
        #expect(queries.withLock { $0 } == 0)
        await engine.listingAlso([WindowListing(window: other, zIndex: 2, onScreen: true)])
        #expect(try await finder.frontWindow(of: app, deadline: deadline)?.number == 71)
        #expect(queries.withLock { $0 } == 1)
    }

    /// A paste into a document behind the app's focused one said "no change" for the focused one,
    /// although the text had arrived.
    @Test func anActionShowsTheWindowItActedInNotTheAppsFocusedOne() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let mac = focusElsewhere()
        await started(engine, sessions, mac)
        let reply = await call(
            [line("set 2 Eggs", .set(id: ElementID(2), text: "Eggs"))], engine: engine, sessions: sessions, mac: mac
        )
        .run()
        #expect(reply.problem == nil)
        #expect(reply.output.contains("in window \"Notes\""))
        #expect(reply.output.contains("~\t2 text entry area (settable) Value: Eggs"))
    }

    @Test(arguments: [false, true])
    func existingVisibleWindowsAreReusedUntilAnotherWindowAppears(hasSibling: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        if hasSibling { await engine.listingAlso([WindowListing(window: other, zIndex: 2, onScreen: true)]) }
        let visible = OSAllocatedUnfairLock<Set<Int>>(initialState: hasSibling ? [70, 71] : [70])
        var mac = MacAccess.calm()
        mac.onScreenWindows = { _ in visible.withLock { $0 } }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions, mac: mac).run()
        _ = await call([line("window Notes", .window(title: "Notes"))], engine: engine, sessions: sessions, mac: mac)
            .run()
        let reads = await engine.windowReads
        let click = line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))
        let same = await call([click], engine: engine, sessions: sessions, mac: mac).run()
        #expect(same.problem == nil)
        #expect(same.output.contains("in window \"Notes\""))
        #expect(await engine.windowReads == reads + 1)

        let fresh = Window(pid: 7, number: 72, title: "Untitled 4", frame: otherFrame)
        await engine.opening(WindowListing(window: fresh, zIndex: 3, onScreen: true))
        await engine.during {
            visible.withLock { _ = $0.insert(72) }
        }
        let changed = await call([click], engine: engine, sessions: sessions, mac: mac).run()
        #expect(changed.problem == nil)
        #expect(changed.output.hasPrefix("Window \"Untitled 4\" in Notes."))
        #expect(await engine.windowReads == reads + 3)
    }

    @Test(arguments: [false, true])
    func explicitWindowSelectionSupersedesAnEarlierOpening(actsAgain: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let mac = focusElsewhere()
        await started(engine, sessions, mac)
        let opened = Window(pid: 7, number: 72, title: "New document", frame: otherFrame)
        await engine.opening(WindowListing(window: opened, zIndex: 3, onScreen: true))
        var lines = [
            line("menu File > New", .menu(path: ["File", "New"])),
            line("window Notes", .window(title: "Notes")),
        ]
        if actsAgain { lines.append(line("menu Format > Bold", .menu(path: ["Format", "Bold"]))) }
        let reply = await call(lines, engine: engine, sessions: sessions, mac: mac).run()
        #expect(reply.problem == nil)
        #expect(reply.output.contains("window \"Notes\"") || reply.output.contains("Window \"Notes\""))
        #expect(!reply.output.contains("New document"))
    }

    @Test func anElementInAnotherWindowSupersedesAnEarlierOpening() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let mac = focusElsewhere()
        await started(engine, sessions, mac)
        _ = await call(
            [line("window Untitled 3", .window(title: "Untitled 3"))], engine: engine, sessions: sessions,
            mac: mac
        ).run()
        let opened = Window(pid: 7, number: 72, title: "New document", frame: otherFrame)
        await engine.opening(WindowListing(window: opened, zIndex: 3, onScreen: true))
        let reply = await call(
            [
                line("menu File > New", .menu(path: ["File", "New"])),
                line("set 2 Eggs", .set(id: ElementID(2), text: "Eggs")),
            ], engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem == nil)
        #expect(reply.output.contains("Value: Eggs"))
        #expect(!reply.output.contains("New document"))
    }

    @Test func anActionThatOpensAWindowShowsTheNewWindow() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let mac = focusElsewhere()
        await started(engine, sessions, mac)
        let opened = Window(pid: 7, number: 72, title: "Untitled 4", frame: Rect(x: 50, y: 50, width: 400, height: 300))
        await engine.opening(WindowListing(window: opened, zIndex: 3, onScreen: true))
        let reply = await call(
            [line("key super+n", .key(chords: [KeyChord(modifiers: [.command], key: .character("n"))]))],
            engine: engine,
            sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem == nil)
        #expect(reply.output.hasPrefix("Window \"Untitled 4\" in Notes."))
    }

    /// Closing an edited document opened its "keep this document?" sheet. The window server lists
    /// the sheet as a window of its own; the output showed another document instead of the sheet.
    @Test func aSheetAnActionOpensShowsInItsOwnWindow() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = focusElsewhere()
        let sheet = Window(pid: 7, number: 73, title: "Save", frame: Rect(x: 100, y: 28, width: 500, height: 200))
        mac.windows = { _ in AccessibilityWindows(owners: [73: 70]) }
        await started(engine, sessions, mac)
        await engine.opening(WindowListing(window: sheet, zIndex: 4, onScreen: true))
        let reply = await call(
            [line("click 3", .click(target: .element(id: ElementID(3)), options: Click()))], engine: engine,
            sessions: sessions, mac: mac
        )
        .run()
        #expect(reply.problem == nil)
        #expect(reply.output.contains("No changes in window \"Notes\"."))
        #expect(!reply.output.contains("Save"))
        // The sheet is not a window to pick: `apps` and code's window list leave it out.
        let finder = AppFinder(engine: engine, mac: mac)
        let titles = await (try? finder.windows(of: 7, deadline: Deadline(fromNow: .seconds(5))))?.map(\.window.title)
        #expect(titles == ["Notes", "Untitled 3"])
    }

    /// Typing in TextEdit made it list a 7 × 6 point helper window; the output followed it and
    /// printed `Window "" in TextEdit.` A window Accessibility does not list is not followed.
    @Test func aHelperWindowAnInputOpensIsNotFollowed() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = focusElsewhere()
        mac.windows = { _ in AccessibilityWindows(windows: [70, 71]) }
        await started(engine, sessions, mac)
        let helper = Window(pid: 7, number: 74, title: "", frame: Rect(x: 10, y: 10, width: 7, height: 6))
        await engine.opening(WindowListing(window: helper, zIndex: 5, onScreen: true))
        let reply = await call([line("type x", .type(text: "x"))], engine: engine, sessions: sessions, mac: mac).run()
        #expect(reply.problem == nil)
        #expect(reply.output.contains("in window \"Notes\""))
        // Nor is a window off screen: TextEdit lists a hidden "Window" dialog while it opens a
        // document, and the output followed it instead of the new document.
        let hidden = Window(pid: 7, number: 75, title: "Window", frame: Rect(x: -800, y: -900, width: 52, height: 20))
        mac.windows = { _ in AccessibilityWindows(windows: [70, 71, 75]) }
        await engine.opening(WindowListing(window: hidden, zIndex: 6, onScreen: false))
        let again = await call([line("type y", .type(text: "y"))], engine: engine, sessions: sessions, mac: mac).run()
        #expect(again.output.contains("in window \"Notes\""))
        // Nor the window-sharing button macOS adds, on screen, to a window being captured.
        let sharing = Window(pid: 7, number: 76, title: "Window", frame: Rect(x: 100, y: 0, width: 52, height: 20))
        mac.windows = { _ in AccessibilityWindows(windows: [70, 71, 75, 76]) }
        await engine.opening(WindowListing(window: sharing, zIndex: 7, onScreen: true))
        let third = await call([line("type z", .type(text: "z"))], engine: engine, sessions: sessions, mac: mac).run()
        #expect(third.output.contains("in window \"Notes\""))
    }

    @Test func anInputOverlayCannotBecomeTheResultWindow() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = focusElsewhere()
        mac.windows = { _ in
            var result = AccessibilityWindows(windows: [70, 71, 74])
            result.inputOverlays = [74]
            return result
        }
        await started(engine, sessions, mac)
        let orb = Window(pid: 7, number: 74, title: "", frame: Rect(x: 30, y: 10, width: 280, height: 168))
        await engine.opening(WindowListing(window: orb, zIndex: 5, onScreen: true))
        let reply = await call([line("type x", .type(text: "x"))], engine: engine, sessions: sessions, mac: mac).run()
        #expect(reply.problem == nil)
        #expect(reply.output.contains("in window \"Notes\""))
    }

    @Test func anActionKeepsItsWindowWhenDiscoveryTemporarilyListsOnlyItsSibling() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = MacAccess.calm()
        mac.windowExists = { $0.number == 70 }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions, mac: mac).run()
        await engine.omitMainFromListing()
        await engine.listingAlso([WindowListing(window: other, zIndex: 2, onScreen: true)])
        let reply = await call(
            [line("set 1 Eggs", .set(id: ElementID(1), text: "Eggs"))], engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem == nil)
        #expect(reply.output.contains("1 text entry area (settable) Value: Eggs"))
    }

    @Test func aHungAppBeforeDispatchFailsWithoutSendingInput() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = MacAccess.calm()
        mac.watchSettle = { _, _, _ throws(EngineError) in throw .appUnavailable }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions, mac: mac).run()
        let reply = await call([line("type x", .type(text: "x"))], engine: engine, sessions: sessions, mac: mac).run()
        #expect(reply.problem?.type == .appNotResponding)
        #expect(reply.problem?.category == .unavailable)
        #expect(reply.problem?.effect == Problem.Effect.none)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func aFailedPressShowsTheSheetItOpenedOnTheOriginalWindow() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let mac = focusElsewhere()
        await started(engine, sessions, mac)
        await engine.failing(at: 1, with: .deliveryUnconfirmed)
        let close = line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))
        // The earlier successful line means ordinary state rendering would follow a newly
        // listed sibling; there is no evidence the failed press wanted to switch windows.
        let sibling = Window(pid: 7, number: 72, title: "Sibling", frame: otherFrame)
        await engine.opening(WindowListing(window: sibling, zIndex: 4, onScreen: true))
        await engine.showingSheet(
            onInput: 1,
            Element(role: "AXSheet", identity: ElementIdentity("discard"), title: "Keep this document?"))
        let reply = await call(
            [line("type x", .type(text: "x")), close], engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem?.type == .outcomeUnknown)
        #expect(reply.problem?.effect == .unknown)
        #expect(reply.output.contains("Keep this document?"))
        #expect(reply.output.contains("Updates in window \"Notes\""))
        #expect(!reply.output.contains("in window \"Sibling\""))
        #expect(await engine.inputs.count == 2)
        #expect(await engine.lastReadBudget <= .seconds(2))
    }

    @Test(arguments: [false, true])
    func textIsVerifiedInItsTargetWhenAnotherWindowOpens(delivered: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = focusElsewhere()
        // The sibling already contains the requested text. Only a change in Notes counts.
        mac.focus = { window in
            guard window.number == 72 else { return .none }
            return FocusReading(
                focused: ("AXTextArea", Rect(x: 0, y: 0, width: 20, height: 20)), selectedText: nil,
                selected: [], value: "Milkx")
        }
        await started(engine, sessions, mac)
        let sibling = Window(pid: 7, number: 72, title: "Sibling", frame: otherFrame)
        await engine.opening(WindowListing(window: sibling, zIndex: 4, onScreen: true))
        await engine.failing(at: 0, with: .effectUnverified)
        if !delivered { await engine.ignoringTyping() }
        let reply = await call([line("type x", .type(text: "x"))], engine: engine, sessions: sessions, mac: mac).run()
        if delivered {
            #expect(reply.problem == nil)
            #expect(reply.output.contains("\"Sibling\""))
        } else {
            #expect(reply.problem?.type == .outcomeUnknown)
            #expect(reply.output.contains("in window \"Notes\""))
            #expect(!reply.output.contains("\"Sibling\""))
        }
        #expect(await engine.inputs.count == 1)
    }

    @Test(arguments: [0, 1, 2])
    func importOnlyFollowsAPickerOpenedByItsOwnInput(pickers: Int) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        await engine.adding([App(pid: 7, name: "Chrome", bundleID: "com.google.Chrome")])
        var mac = MacAccess.calm()
        mac.browserSurface = { _ in .page(url: "https://docs.google.com/spreadsheets/d/example/edit") }
        mac.fileMenuIsReady = { _, titles in titles == ["Import i"] }
        let item = Element(
            role: "AXMenuItem", identity: ElementIdentity("import"), locator: ElementLocator("import"),
            title: "Import i")
        let menu = Element(role: "AXMenu", identity: ElementIdentity("file"), children: [item])
        let page = Element(role: "AXWebArea", identity: ElementIdentity("page"), children: [menu])
        let set = line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))
        _ = await call([line("app Chrome", .app(name: "Chrome"))], engine: engine, sessions: sessions, mac: mac).run()
        await engine.showingSheet(onInput: 0, page)
        let initial = await call([set], engine: engine, sessions: sessions, mac: mac).run()
        #expect(initial.output.contains("Import i"))

        func listing(_ number: Int, _ title: String) -> WindowListing {
            WindowListing(
                window: Window(pid: 7, number: number, title: title, frame: otherFrame), zIndex: number, onScreen: true)
        }
        let picker = Element(role: "AXWindow", subrole: "AXDialog", title: "Import file")
        await engine.opening(listing(71, "Earlier picker"), onInput: 1, root: picker)
        await engine.opening(listing(73, "Other document"), onInput: 2, root: Element(role: "AXWindow"))
        if pickers > 0 { await engine.opening(listing(72, "New picker"), onInput: 2, root: picker) }
        if pickers > 1 { await engine.opening(listing(74, "Second picker"), onInput: 2, root: picker) }
        let click = line("click 6", .click(target: .element(id: ElementID(6)), options: Click()))
        let result = await call([set, click], engine: engine, sessions: sessions, mac: mac).run()
        if pickers == 1 {
            #expect(result.problem == nil)
            #expect(result.output.contains("New picker"))
        } else {
            #expect(result.problem?.type == .outcomeUnknown)
            #expect(result.output.contains("in window \"Notes\""))
        }
        #expect(await engine.inputs.count == 3)
        #expect(await engine.inputs.last == .clickElement(ElementLocator("import"), Click()))
    }

    @Test(arguments: [71, 72, 74])
    func aFailedButtonPressOnlyFollowsItsNewlyReportedWindow(received: Int) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let mac = focusElsewhere()
        await started(engine, sessions, mac)
        for number in [72, 73] {
            let window = Window(pid: 7, number: number, title: "Opened \(number)", frame: otherFrame)
            await engine.opening(
                WindowListing(window: window, zIndex: number, onScreen: true), onInput: 0,
                root: Element(role: "AXWindow"))
        }
        await engine.failing(at: 0, with: .verifyOpenedWindow(pid: 7, number: received))
        let click = line("click 3", .click(target: .element(id: ElementID(3)), options: Click()))
        let result = await call([click], engine: engine, sessions: sessions, mac: mac).run()
        if received == 72 {
            #expect(result.problem == nil)
            #expect(result.output.contains("Window \"Opened 72\""))
        } else {
            #expect(result.problem?.type == .outcomeUnknown)
            #expect(result.output.contains("in window \"Notes\""))
        }
        #expect(await engine.inputs.count == 1)
    }

    @Test func whenTheWindowClosesTheAppsFrontWindowIsShown() async throws {
        let engine = ScriptedEngine()
        let mac = focusElsewhere()
        await engine.listingAlso([WindowListing(window: other, zIndex: 2, onScreen: true)])
        let finder = AppFinder(engine: engine, mac: mac)
        let gone = Window(pid: 7, number: 99, title: "Closed")
        let shown = try await finder.window(
            after: gone, opened: [70, 71, 99], of: engine.notes, deadline: Deadline(fromNow: .seconds(5)))
        #expect(shown?.number == 71)
        #expect(await engine.windowReads == 1)
    }
}
