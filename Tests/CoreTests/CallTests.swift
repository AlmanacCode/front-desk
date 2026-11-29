// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire
import os

@testable import Core

struct CallTests {
    private let agent = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("claude:a")

    private func call(
        _ lines: [BatchLine], engine: ScriptedEngine, sessions: Sessions,
        deadline: Deadline = Deadline(fromNow: .seconds(30)), mac: MacAccess = .calm(),
        connected: @escaping @Sendable () -> Bool = { true }
    ) -> Call {
        return Call(
            session: session, agent: agent,
            request: RunRequest(session: session, shell: .claudeCode, deadline: deadline, lines: lines),
            engine: engine, sessions: sessions, mac: mac,
            instructions: AppInstructions(texts: ["com.apple.Notes": "Notes\n- Use paste."]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            connected: connected)
    }

    private func line(_ text: String, _ command: Command) -> BatchLine { BatchLine(text: text, command: command) }

    @Test func oversizedUpdateKeepsItsFirstChangedControls() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let rows = (0..<500).map { index in
            Element(
                role: "AXButton", identity: ElementIdentity("row-\(index)"),
                title: "Choice \(index) " + String(repeating: "a", count: 80))
        }
        await engine.showingSheet(
            onInput: 0, Element(role: "AXSheet", identity: ElementIdentity("sheet"), children: rows))
        let click = line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))
        let result = await call([click], engine: engine, sessions: sessions).run()
        #expect(result.problem == nil)
        #expect(result.output.contains("Choice 0 "))
        #expect(!result.output.contains("Choice 499 "))
        #expect(result.output.contains("update lines"))
        #expect(result.output.contains("The whole tree is in"))
    }

    @Test func appSummariesSkipWindowDiscovery() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let call = call([], engine: engine, sessions: sessions)
        var run = try await call.open().get()
        let summary = await call.serve(ScriptCall(app: nil, operation: .appSummaries), &run)
        #expect(await engine.windowReads == 0)
        let detailed = await call.serve(ScriptCall(app: nil, operation: .apps), &run)
        #expect(await engine.windowReads == 1)
        await call.handBack(&run)
        guard case .done(.apps(let summaries), _) = summary, case .done(.apps(let details), _) = detailed else {
            Issue.record("Expected two app lists")
            return
        }
        #expect(summaries.map(\.name) == details.map(\.name))
        #expect(summaries.allSatisfy { $0.windows.isEmpty })
        #expect(details.first?.windows == ["Notes"])
    }

    @Test func aClickWithoutDeliveryEvidenceNeedsAVisibleChange() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let click = line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))

        await engine.failing(at: 0, with: .effectUnverified)
        let reads = await engine.treeReads
        let unchanged = await call([click], engine: engine, sessions: sessions).run()
        #expect(await engine.treeReads - reads == 2)
        #expect(unchanged.problem?.type == .outcomeUnknown)
        #expect(unchanged.ran.isEmpty)
        #expect(unchanged.output.contains("No changes in window"))
        #expect(await engine.inputs.count == 1)

        await engine.changingTitleOnNextInput(to: "Another document")
        await engine.failing(at: 1, with: .effectUnverified)
        let changed = await call([click], engine: engine, sessions: sessions).run()
        #expect(changed.problem == nil)
        #expect(changed.output.contains("Another document"))
        #expect(await engine.inputs.count == 2)
    }

    @Test(arguments: [false, true], [false, true])
    func uncertainNativeClicksRequireComparableFocusReadings(pixel: Bool, selectionChanged: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = MacAccess.calm()
        mac.focus = { _ in
            let delivered = await !engine.inputs.isEmpty
            if !selectionChanged && !delivered { return .none }
            return FocusReading(
                focused: ("AXTextArea", Rect(x: 0, y: 0, width: 50, height: 20)),
                selectedText: delivered ? "Milk" : "", selected: [])
        }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions, mac: mac).run()
        let target: Target = pixel ? .point(at: ScreenshotPoint(x: 10, y: 10)) : .element(id: ElementID(2))
        await engine.failing(at: 0, with: .effectUnverified)
        let reply = await call(
            [line("click", .click(target: target, options: Click()))], engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem?.type == (selectionChanged ? nil : .outcomeUnknown))
        #expect(await engine.inputs.count == 1)
    }

    @Test(arguments: [false, true], [false, true])
    func selectionAloneDoesNotConfirmClickingAWebRow(advertisesPress: Bool, clickLabel: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        func sidebar(selected: Bool) -> Element {
            let label = Element(
                role: "AXStaticText", identity: ElementIdentity("link-label"), locator: ElementLocator("link-label"),
                value: "Second page")
            let row = Element(
                role: "AXRow", identity: ElementIdentity("link-row"), locator: ElementLocator("link-row"),
                roleDescription: "row", selected: selected, actions: advertisesPress ? ["AXPress"] : [],
                children: [label])
            return Element(role: "AXWebArea", identity: ElementIdentity("page"), children: [row])
        }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(onInput: 0, sidebar(selected: false))
        let open = line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))
        let initial = await call([open], engine: engine, sessions: sessions).run()
        #expect(initial.output.contains("6 element Value: Second page"))

        await engine.showingSheet(onInput: 1, sidebar(selected: true))
        let id = clickLabel ? 6 : 5
        let click = line("click \(id)", .click(target: .element(id: ElementID(id)), options: Click()))
        let reply = await call([click], engine: engine, sessions: sessions).run()
        #expect(reply.problem?.type == .outcomeUnknown)
        #expect(reply.output.contains("row (selected)"))
        #expect(await engine.inputs.count == 2)
    }

    @Test(arguments: ["AXMenuItem", "AXPopUpButton", "AXButton"], [false, true])
    func aWebClickNeedsAnObservedChangeEvenWithASuccessfulReceipt(role: String, byPoint: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let control = Element(
            role: role, identity: ElementIdentity("toolbar"), locator: ElementLocator("toolbar"),
            title: "Data")
        let frame = Rect(x: 0, y: 100, width: 800, height: 500)
        let page = Element(role: "AXWebArea", identity: ElementIdentity("page"), frame: frame, children: [control])
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(onInput: 0, page)
        _ = await call(
            [line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions
        ).run()

        let click =
            byPoint
            ? line("click 40,40", .click(target: .point(at: ScreenshotPoint(x: 40, y: 40)), options: Click()))
            : line("click 5", .click(target: .element(id: ElementID(5)), options: Click()))
        var mac = MacAccess.calm()
        mac.focus = { _ in
            await engine.inputs.count > 1
                ? FocusReading(focused: ("AXWebArea", frame), selectedText: nil, selected: []) : .none
        }
        let unchanged = await call([click], engine: engine, sessions: sessions, mac: mac).run()
        #expect(unchanged.problem?.type == .outcomeUnknown)
        #expect(unchanged.ran.isEmpty)
        #expect(unchanged.output.contains("No changes in window"))
        #expect(unchanged.output.contains("did not show a change"))
        #expect(await engine.inputs.count == 2)

        let menu = Element(role: "AXMenu", identity: ElementIdentity("menu"), title: "Data actions")
        await engine.showingSheet(
            onInput: 2, Element(role: "AXWebArea", identity: ElementIdentity("page"), children: [control, menu]))
        let changed = await call([click], engine: engine, sessions: sessions).run()
        #expect(changed.problem == nil)
        #expect(changed.ran == [click.text])
        #expect(changed.output.contains("Data actions"))
        #expect(await engine.inputs.count == 3)

        await engine.returningPartialReads(afterInputs: 4)
        await engine.showingSheet(onInput: 3, page)
        let partial = await call([click], engine: engine, sessions: sessions).run()
        #expect(partial.problem?.type == .outcomeUnknown)
        #expect(partial.output.contains("Some controls may be missing"))
        #expect(await engine.inputs.count == 4)
    }

    @Test func aWebRowCanNavigateAfterTheFirstObservation() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let row = Element(
            role: "AXRow", identity: ElementIdentity("row"), locator: ElementLocator("row"),
            roleDescription: "row", title: "Second page")
        let web = Element(role: "AXWebArea", identity: ElementIdentity("page"), children: [row])
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(onInput: 0, web)
        _ = await call([line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions)
            .run()
        await engine.changingTitleOnNextInput(to: "Second page", afterFirstRead: true)

        let click = line("click 5", .click(target: .element(id: ElementID(5)), options: Click()))
        let reply = await call([click], engine: engine, sessions: sessions).run()

        #expect(reply.problem == nil)
        #expect(reply.output.contains("Second page"))
        #expect(await engine.inputs.count == 2)
    }

    @Test(arguments: [true, false], ["Download d", "Download d ►", "Import i"])
    func aSheetsMenuClickRequiresTheRequestedMenuOrDialog(ready: Bool, itemTitle: String) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        await engine.adding([App(pid: 7, name: "Chrome", bundleID: "com.google.Chrome")])
        var mac = MacAccess.calm()
        mac.browserSurface = {
            $0.number == 70 ? .page(url: "https://docs.google.com/spreadsheets/d/example/edit") : .native
        }
        mac.fileMenuIsReady = { $0.number == 70 && $1.contains(itemTitle) && ready }
        let file = Element(
            role: "AXMenuItem", identity: ElementIdentity("file"), locator: ElementLocator("file"), title: "File")
        let bar = Element(role: "AXMenuBar", identity: ElementIdentity("bar"), children: [file])
        let choice = Element(
            role: "AXMenuItem", identity: ElementIdentity("download"), locator: ElementLocator("download"),
            title: itemTitle, enabled: true)
        func page(_ popup: Bool) -> Element {
            Element(
                role: "AXWebArea", identity: ElementIdentity("page"),
                children: [bar]
                    + (popup ? [Element(role: "AXMenu", identity: ElementIdentity("popup"), children: [choice])] : [])
            )
        }
        _ = await call([line("app Chrome", .app(name: "Chrome"))], engine: engine, sessions: sessions, mac: mac).run()
        await engine.showingSheet(onInput: 0, page(false))
        _ = await call(
            [line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions, mac: mac
        ).run()
        await engine.showingSheet(onInput: 1, page(true))
        // A browser can publish an unrelated window while the requested menu opens.
        let sibling = Window(
            pid: 7, number: 72, title: "Other document", frame: Rect(x: 20, y: 20, width: 600, height: 400))
        await engine.opening(WindowListing(window: sibling, zIndex: 3, onScreen: true))
        let reads = await engine.treeReads
        let listings = await engine.windowReads
        let opened = await call(
            [line("click 6", .click(target: .element(id: ElementID(6)), options: Click()))], engine: engine,
            sessions: sessions, mac: mac
        ).run()
        #expect(await engine.treeReads == reads + 2)
        #expect(await engine.windowReads == listings)
        #expect(opened.problem == nil)
        #expect(opened.output.contains(itemTitle))
        #expect(await engine.inputs.last == .clickElement(ElementLocator("file"), Click()))
        #expect(await engine.destinations.last == .window(engine.window))
        // Dismissing File alone is not evidence that the Download submenu opened.
        if itemTitle == "Import i" {
            var original = page(false)
            original.children.append(Element(role: "AXDialog", title: "Import file"))
            await engine.showingSheet(onInput: 2, original)
            let fresh = Window(pid: 7, number: 73, title: "Unrelated", frame: sibling.frame)
            await engine.opening(WindowListing(window: fresh, zIndex: 4, onScreen: true))
        } else {
            await engine.showingSheet(onInput: 2, page(false))
        }
        let clicked = await call(
            [line("click 8", .click(target: .element(id: ElementID(8)), options: Click()))], engine: engine,
            sessions: sessions, mac: mac
        ).run()
        if ready && itemTitle == "Import i" {
            #expect(clicked.problem == nil)
            #expect(clicked.output.contains("Import file"))
            #expect(await engine.inputs.last == .clickElement(ElementLocator("download"), Click()))
            #expect(await engine.inputs.count == 3)
        } else if ready {
            #expect(clicked.problem?.type == .outcomeUnknown)
            #expect(await engine.inputs.last == .clickElement(ElementLocator("download"), Click()))
            #expect(await engine.inputs.count == 3)
        } else {
            #expect(clicked.problem?.type == .appChanged)
            #expect(await engine.inputs.count == 2)
        }
    }

    @Test(arguments: [
        MacAccess.BrowserSurface.page(url: "https://example.com"), .page(url: nil), .unavailable, .native,
    ])
    func aChromeDragRequiresANativeSurface(_ surface: MacAccess.BrowserSurface) async {
        let engine = ScriptedEngine()
        await engine.adding([App(pid: 7, name: "Chrome", bundleID: "com.google.Chrome")])
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = MacAccess.calm()
        mac.browserSurface = { _ in surface }
        _ = await call([line("app Chrome", .app(name: "Chrome"))], engine: engine, sessions: sessions, mac: mac).run()
        let command = line("drag 1,2 99,2", .drag(from: .init(x: 1, y: 2), to: .init(x: 99, y: 2)))
        let reply = await call([command], engine: engine, sessions: sessions, mac: mac).run()
        if surface == .native {
            #expect(await engine.inputs.count == 1)
            return
        }
        #expect(reply.problem?.type == .backgroundDragUnavailable)
        #expect(reply.problem?.effect == Problem.Effect.none)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func aChromeWindowThatBecomesAWebPageDuringPreparationGetsNoDrag() async {
        let engine = ScriptedEngine()
        await engine.adding([App(pid: 7, name: "Chrome", bundleID: "com.google.Chrome")])
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = MacAccess.calm()
        let surface = OSAllocatedUnfairLock(initialState: MacAccess.BrowserSurface.native)
        mac.browserSurface = { _ in surface.withLock { $0 } }
        mac.watchSettle = { _, _, _ in
            surface.withLock { $0 = .page(url: nil) }
            return SettleWait { _ in }
        }
        _ = await call([line("app Chrome", .app(name: "Chrome"))], engine: engine, sessions: sessions, mac: mac).run()
        let drag = line("drag 1,2 99,2", .drag(from: .init(x: 1, y: 2), to: .init(x: 99, y: 2)))
        let reply = await call([drag], engine: engine, sessions: sessions, mac: mac).run()
        #expect(reply.problem?.type == .backgroundDragUnavailable)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func aCallerThatLeavesDuringObservationSetupCannotSendInput() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let waiting = OSAllocatedUnfairLock(initialState: true)
        let limit = Deadline(fromNow: .seconds(5))
        var mac = MacAccess.calm()
        mac.watchSettle = { _, _, deadline in
            #expect(deadline == limit)
            waiting.withLock { $0 = false }
            return SettleWait { _ in }
        }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let click = line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))
        let result = await call(
            [click], engine: engine, sessions: sessions, deadline: limit, mac: mac,
            connected: { waiting.withLock { $0 } }
        ).run()
        #expect(result.output.isEmpty)
        #expect(result.problem?.type == .deadlineReached)
        #expect(result.problem?.effect == Problem.Effect.none)
        #expect(result.ran.isEmpty)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func onlySheetsDocumentOriginsUseMenuConfirmation() {
        #expect(SheetsMenu.isSpreadsheet("https://docs.google.com/spreadsheets/u/0/d/example/edit"))
        for address in [
            nil, "file:///spreadsheets/d/example", "https://docs.google.com.evil.example/spreadsheets/d/x",
            "https://docs.google.com@other.example/spreadsheets/d/x", "https://docs.google.com/document/d/x",
            "http://docs.google.com/spreadsheets/d/x", "https://docs.google.com:8443/spreadsheets/d/x",
            "https://docs.google.com/spreadsheets/d/",
        ] {
            #expect(!SheetsMenu.isSpreadsheet(address))
        }
    }

    @Test func highlightingAWebMenuBarItemDoesNotConfirmItsMenuOpened() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        func page(selected: Bool) -> Element {
            let file = Element(
                role: "AXMenuItem", identity: ElementIdentity("file"), locator: ElementLocator("file"), title: "File",
                selected: selected, focused: selected)
            return Element(
                role: "AXWebArea", identity: ElementIdentity("web"),
                children: [Element(role: "AXMenuBar", identity: ElementIdentity("bar"), children: [file])])
        }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(onInput: 0, page(selected: false))
        _ = await call([line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions)
            .run()
        await engine.showingSheet(onInput: 1, page(selected: true))
        let clicked = await call(
            [line("click 6", .click(target: .element(id: ElementID(6)), options: Click()))], engine: engine,
            sessions: sessions
        ).run()
        #expect(clicked.problem?.type == .outcomeUnknown)
        #expect(await engine.inputs.count == 2)
    }

    @Test(arguments: [false, true])
    func uncertainTypingRequiresAChangeInTheIntendedField(ignored: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = MacAccess.calm()
        if ignored {
            await engine.ignoringTyping()
            mac.focus = { _ in
                let sent = await !engine.inputs.isEmpty
                return FocusReading(
                    focused: ("AXTextArea", Rect(x: sent ? 100 : 0, y: 0, width: 100, height: 40)),
                    selectedText: nil, selected: [], value: sent ? "tea" : "Milk")
            }
        }
        await engine.failing(at: 0, with: .effectUnverified)
        let reply = await call(
            [line("app Notes", .app(name: "Notes")), line("type tea", .type(text: "tea"))],
            engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem?.type == (ignored ? .outcomeUnknown : nil))
        #expect(reply.output.contains(ignored ? "Value: Milk" : "Value: Milktea"))
        #expect(await engine.inputs == [.type("tea")])
    }

    @Test func appPrintsInstructionsOnceThenTheFullTree() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let first = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        #expect(first.problem == nil)
        #expect(
            first.output == """
                <front_desk_guide>
                Notes
                - Use paste.
                </front_desk_guide>
                Window "Notes" in Notes.
                0 standard window Notes, Secondary Actions: Raise
                \t1 text entry area (settable) Value: Milk
                \t2 button Done
                \t3 text Value: Shopping
                Focus: 1 text entry area (settable) Value: Milk
                """)
        let again = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        #expect(again.output.hasPrefix("Window \"Notes\" in Notes.\n0 standard window"))
        let full = await call(
            [line("state --full", .state(full: true, screenshot: false))], engine: engine, sessions: sessions
        ).run()
        #expect(full.output.hasPrefix("<front_desk_guide>"))
    }

    @Test func aBatchRunsEveryLineAndPrintsWhatChangedOnce() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let reply = await call(
            [line("set 1 Eggs", .set(id: ElementID(1), text: "Eggs")), line("type , bread", .type(text: ", bread"))],
            engine: engine, sessions: sessions
        ).run()
        #expect(reply.problem == nil)
        #expect(reply.ran == ["set 1 Eggs", "type , bread"])
        #expect(
            reply.output == """
                Updates in window "Notes" (~ changed, + added).
                ~\t1 text entry area (settable) Value: Eggs, bread
                Focus: 1 text entry area (settable) Value: Eggs, bread
                """)
        #expect(await engine.cursors == ["Claude Code"])
    }

    @Test func aBatchStopsAtTheFirstFailingLineAndSaysWhatRan() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.failing(at: 1, with: .refused(.elementGone))
        let reply = await call(
            [
                line("set 1 Eggs", .set(id: ElementID(1), text: "Eggs")),
                line("click 2", .click(target: .element(id: ElementID(2)), options: Click())),
                line("type never", .type(text: "never")),
            ], engine: engine, sessions: sessions
        ).run()
        let problem = try #require(reply.problem)
        #expect(problem.type == .elementGone)
        #expect(problem.effect == .partial)
        #expect(problem.context["ran"] == .array([.string("set 1 Eggs")]))
        #expect(reply.ran == ["set 1 Eggs"])
        #expect(await engine.inputs.count == 2)
        #expect(reply.output.contains("~\t1 text entry area (settable) Value: Eggs"))
        #expect(
            reply.output.hasSuffix(
                "Line 2 (click 2) did not run [element_gone]. The lines before it ran:\n  set 1 Eggs"))
    }

    /// A sheet over the element is not the element gone: the agent is told to deal with the sheet,
    /// and sees the state to do it from.
    @Test func anElementBehindASheetIsCoveredNotGone() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.failing(at: 0, with: .refused(.elementCovered))
        let reply = await call(
            [line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))], engine: engine,
            sessions: sessions
        ).run()
        let problem = try #require(reply.problem)
        #expect(problem.type == .elementCovered)
        #expect(problem.category == .conflict)
        #expect(problem.detail.hasPrefix("Element 2 is behind a sheet in Notes, so your command did not run."))
        #expect(reply.output.contains("No changes in window \"Notes\"."))
    }

    @Test func idsAreCheckedBeforeAnythingRuns() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let none = await call([line("type hi", .type(text: "hi"))], engine: engine, sessions: sessions).run()
        #expect(none.problem?.type == .appNotChosen)
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let unknown = await call(
            [line("click 40", .click(target: .element(id: ElementID(40)), options: Click()))], engine: engine,
            sessions: sessions
        )
        .run()
        #expect(unknown.problem?.type == .elementUnknown)
        let inert = await call(
            [line("click 3", .click(target: .element(id: ElementID(3)), options: Click()))], engine: engine,
            sessions: sessions
        )
        .run()
        #expect(inert.problem?.type == .actionNotFound)
        let action = await call(
            [line("action 0 Close", .action(id: ElementID(0), name: "Close"))], engine: engine, sessions: sessions
        )
        .run()
        #expect(action.problem?.detail.contains("Raise") == true)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func secondaryActionsGoByTheirRawName() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let reply = await call(
            [line("action 0 raise", .action(id: ElementID(0), name: "raise"))], engine: engine, sessions: sessions
        )
        .run()
        #expect(reply.problem == nil)
        #expect(await engine.inputs == [.press(ElementLocator("window"), action: "AXRaise")])
    }

    @Test func aBatchPastTheShellsLimitStopsBeforeTheNextLine() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let reply = await call(
            [line("type a", .type(text: "a")), line("type b", .type(text: "b"))], engine: engine, sessions: sessions,
            deadline: Deadline(fromNow: .milliseconds(500))
        ).run()
        #expect(reply.problem?.type == .deadlineReached)
        #expect(reply.ran == ["type a"])
    }

    /// A paste is an Accessibility insert at the caret: the person's clipboard is not part of it.
    @Test func aPasteIsAnInsert() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let reply = await call([line("paste hi", .paste(text: "hi\n\"x\""))], engine: engine, sessions: sessions).run()
        #expect(reply.problem == nil)
        #expect(await engine.inputs.last == .insert("hi\n\"x\""))
    }

    /// An app that takes no insert gets one line typed as keys, in the background; text with a line
    /// break is refused, since Return could send it.
    @Test func aPasteTheAppRefusesIsTypedOrRefusedNeverInFront() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.refusingInserts()
        let typed = await call([line("paste hi", .paste(text: "hi"))], engine: engine, sessions: sessions).run()
        #expect(typed.problem == nil)
        #expect(await engine.inputs.last == .type("hi"))
        let lines = await call([line("paste a", .paste(text: "a\r\nb"))], engine: engine, sessions: sessions).run()
        #expect(lines.problem?.type == .waitingForPerson)
        #expect(await engine.inputs.last == .type("hi"))
    }

    @Test func aStoppedAgentRunsNothing() async {
        let engine = ScriptedEngine()
        let stops = StopSwitch(file: nil, now: .now)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        _ = stops.stop(session, at: .now)
        let reply = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        #expect(reply.problem?.type == .userStopped)
        #expect(reply.output.isEmpty)
    }

    /// Stop ends the agent's cursor while its action is in flight; the read after it is refused.
    /// The agent hears that the user stopped it, not that something failed.
    @Test func aStopDuringAnActionSaysTheUserStoppedYou() async {
        let engine = ScriptedEngine()
        let stops = StopSwitch(file: nil, now: .now)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let session = session
        await engine.stoppingDuringNextInput { _ = stops.stop(session, at: .now) }
        let reply = await call([line("type ~~", .type(text: "~~"))], engine: engine, sessions: sessions).run()
        #expect(reply.problem?.type == .userStopped)
        #expect(reply.problem?.effect == .applied)
        #expect(reply.problem?.exitStatus == 81)
    }

    @Test func screenshotExportsComeFromTheSessionCache() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let reply = await call(
            [line("app Notes", .app(name: "Notes")), line("screenshot", .screenshot(file: "wanted.jpg"))],
            engine: engine, sessions: sessions
        ).run()
        let capture = try #require(reply.screenshot)
        #expect(reply.problem == nil)
        #expect(capture.path.hasSuffix(".jpg"))
        #expect(!capture.path.hasSuffix("/wanted.jpg"))
        #expect(reply.exports == [capture])
    }

    @Test func screenshotsFitCodexsSize() {
        #expect(Call.longestSide(Rect(x: 0, y: 0, width: 1_800, height: 1_200)) == 1_152)
        #expect(Call.longestSide(Rect(x: 0, y: 0, width: 3_000, height: 2_000)) == 1_152)
        #expect(Call.longestSide(Rect(x: 0, y: 0, width: 600, height: 400)) == 600)
        #expect(Call.longestSide(Rect(x: 0, y: 0, width: 4_000, height: 400)) == 2_048)
    }

    /// Accessibility lists no window on another desktop; the window server does, off screen.
    @Test func aTitledWindowOnAnotherDesktopIsStillOneToPick() {
        let away = WindowListing(
            window: Window(pid: 7, number: 71, title: "Plan", frame: Rect(x: 0, y: 0, width: 800, height: 600)),
            zIndex: nil, onScreen: false)
        let helper = WindowListing(
            window: Window(pid: 7, number: 72, title: "", frame: Rect(x: 0, y: 0, width: 800, height: 600)),
            zIndex: nil, onScreen: false)
        let windows = AppFinder.AppWindows(all: [away, helper], owners: [:], accessible: [70])
        #expect(windows.listings.map(\.window.number) == [71])
    }

    @Test func withoutScreenRecordingWindowsAreFoundByTheirAccessibilityTitles() async throws {
        let engine = ScriptedEngine()
        // The window server's titles are empty without Screen Recording.
        await engine.listing(title: "")
        var mac = MacAccess.calm()
        mac.windows = { pid in AccessibilityWindows(titles: pid == 7 ? [70: "Shopping list"] : [:]) }
        let finder = AppFinder(engine: engine, mac: mac)
        let notes = engine.notes
        let window = try await finder.window(titled: "shopping", of: notes, deadline: Deadline(fromNow: .seconds(5)))
        #expect(window.number == 70 && window.title == "Shopping list")
        let front = try await finder.frontWindow(of: notes, deadline: Deadline(fromNow: .seconds(5)))
        #expect(front?.title == "Shopping list")
    }
}
