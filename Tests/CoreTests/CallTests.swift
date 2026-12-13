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
        peer: (SessionKey, Agent)? = nil, clock: CallClock = .continuous
    ) -> Call {
        let (session, agent) = peer ?? (self.session, self.agent)
        return Call(
            session: session, agent: agent,
            request: RunRequest(session: session, shell: .claudeCode, deadline: deadline, lines: lines),
            engine: engine, sessions: sessions, mac: mac,
            instructions: AppInstructions(texts: ["com.apple.Notes": "Notes\n- Use paste."]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock)
    }

    private func line(_ text: String, _ command: Command) -> BatchLine { BatchLine(text: text, command: command) }

    @Test func browserEditsSurviveARefusedCloseInTheActionReport() async throws {
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let script = call([], engine: ScriptedEngine(), sessions: sessions)
        var run = try await script.open().get()
        let refusal = Problem(.appChanged, detail: "Leave the draft open.")
        run.recordBrowserAction(.state(tabID: 9, full: true, screenshot: false), problem: nil)
        run.recordBrowserAction(.type(tabID: 9, text: "private draft"), problem: nil)
        run.recordBrowserAction(.close(tabID: 9), problem: refusal)
        let failure = ScriptFailure(cause: .problem(problem: refusal), line: 3, source: nil)
        let reply = await script.close(&run, outcome: .finished(ScriptEnding(failure: failure)), note: nil)
        #expect(reply.problem?.effect == .partial)
        #expect(reply.ran == ["enter text"])
        #expect(!reply.output.contains("private draft"))
        #expect(!reply.output.contains("No action ran"))
    }

    @Test(arguments: [true, false], [true, false, nil] as [Bool?])
    func boundClosureNeedsWindowServerConfirmation(observeImmediately: Bool, exists: Bool?) async throws {
        let time = ManualClock()
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let sibling = Window(pid: 7, number: 71, title: "Sibling")
        await engine.listingAlso([WindowListing(window: sibling, zIndex: 2, onScreen: true)])
        let visible = OSAllocatedUnfairLock<Bool?>(initialState: true)
        var mac = MacAccess.calm()
        mac.windowExists = { window in
            // Accessibility drops the closing window before its animation finishes.
            if window.number != 70 || time.now - time.start < .milliseconds(85) { return true }
            return visible.withLock { $0 }
        }
        let script = call([], engine: engine, sessions: sessions, mac: mac, clock: time.clock)
        var run = try await script.open().get()
        let choose = ScriptCall(app: nil, operation: .command(command: .app(name: "Notes"), emit: false))
        guard case .done(.app(let app), _) = await script.serve(choose, &run) else {
            Issue.record("Could not select Notes")
            return
        }
        let bind = ScriptCall(app: app, operation: .command(command: .window(title: "Notes"), emit: true))
        _ = await script.serve(bind, &run)
        let handle = ScriptApp(pid: app.pid, name: app.name, bundleId: app.bundleId, windowNumber: 70)
        let window = engine.window
        #expect(await sessions.holder(of: window) != nil)
        #expect(run.state.element(ElementID(2)) != nil)
        await engine.closingDuringNextInput(readError: observeImmediately ? .refused(.windowGone) : .appUnavailable)
        await engine.during { visible.withLock { $0 = exists } }
        if observeImmediately { await engine.failing(at: 0, with: .effectUnverified) }
        let click = ScriptCall(
            app: handle,
            operation: .command(command: .click(target: .element(id: ElementID(2)), options: Click()), emit: true))
        let result = await script.serve(click, &run)
        let reply = await script.close(&run, outcome: .finished(ScriptEnding()), note: nil)
        #expect(await engine.inputs.count == 1)
        #expect(!reply.output.contains("Sibling"))
        #expect((await sessions.holder(of: window) == nil) == (exists == false))
        #expect((run.state.revisions[window] == nil) == (exists == false))
        if exists == false {
            #expect(run.state.baselines[window] == nil)
            #expect(!run.state.issuedIn.values.contains(window))
            #expect(!run.state.scriptWindows.contains(window))
            var again = try await script.open().get()
            guard case .failed(let refusal) = await script.serve(click, &again) else {
                Issue.record("Stale handle accepted an action")
                return
            }
            #expect(refusal.type == .windowNotOpen)
            #expect(await engine.inputs.count == 1)
            await script.handBack(&again)
            if case .failed(let problem) = result { Issue.record("Closure refused: \(problem)") }
            #expect(reply.problem == nil)
            #expect(reply.output.contains("Window \"Notes\" in Notes is closed."))
        } else if case .failed(let problem) = result {
            #expect(problem.type == .appNotResponding)
        } else {
            #expect(reply.problem != nil)
        }
    }

    @Test func documentHandlesKeepTheirOwnMenusAndRefuseSiblingElements() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let first = Window(pid: 7, number: 71, title: "Manifest.pdf")
        let second = Window(pid: 7, number: 72, title: "Archive.pdf")
        await engine.listingAlso([first, second].map { WindowListing(window: $0, zIndex: 2, onScreen: true) })
        var mac = MacAccess.calm()
        mac.windowExists = { _ in true }
        let script = call([], engine: engine, sessions: sessions, mac: mac)
        var run = try await script.open().get()
        func select(_ window: Window) -> ScriptCall {
            ScriptCall(app: nil, operation: .command(command: .app(name: window.title), emit: true))
        }
        guard case .done(.app(let a), _) = await script.serve(select(first), &run),
            case .done(.app(let b), _) = await script.serve(select(second), &run)
        else {
            Issue.record("Both document selections should succeed")
            return
        }
        #expect(a.windowNumber == first.number)
        #expect(b.windowNumber == second.number)
        let siblingID = try #require(run.state.issuedIn.first(where: { $0.value == second })?.key)
        let wrong = ScriptCall(
            app: a, operation: .command(command: .click(target: .element(id: siblingID), options: Click()), emit: true))
        guard case .failed = await script.serve(wrong, &run) else {
            Issue.record("A sibling ID crossed windows")
            return
        }
        let menu = ScriptCall(app: a, operation: .command(command: .menu(path: ["File", "Export…"]), emit: true))
        guard case .done = await script.serve(menu, &run) else {
            Issue.record("Menu did not reach the first document")
            return
        }
        #expect(await engine.destinations == [.window(first)])
        let sibling = ScriptCall(
            app: b, operation: .command(command: .state(full: true, screenshot: false), emit: true))
        _ = await script.serve(sibling, &run)
        #expect(run.script.acted.map(\.bound) == [first])
        await engine.listingAlso([WindowListing(window: second, zIndex: 1, onScreen: true)])
        let read = ScriptCall(app: a, operation: .command(command: .state(full: true, screenshot: false), emit: true))
        guard case .failed = await script.serve(read, &run) else {
            Issue.record("Closed handle followed a sibling")
            return
        }
    }

    @Test(arguments: [false, true])
    func anUnboundDocumentMenuDoesNotReachTheEngine(shortcut: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let menu =
            shortcut
            ? line("key super+l", .key(chords: [KeyChord(modifiers: [.command], key: .character("l"))]))
            : line("menu File > Export…", .menu(path: ["File", "Export…"]))
        var mac = MacAccess.calm()
        mac.prepareMenu = { app, window in
            #expect(app.pid == 7)
            #expect(window == engine.window)
            return false
        }
        let reply = await call(
            [line("app Notes", .app(name: "Notes")), menu], engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem?.type == .appChanged)
        #expect(await engine.inputs.isEmpty)
        #expect(!reply.ran.contains(menu.text))
    }

    @Test func stoppingWhileChoosingTheDocumentPreventsTheMenuPress() async {
        let engine = ScriptedEngine()
        let stops = StopSwitch(file: nil, now: .now)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let session = session
        var mac = MacAccess.calm()
        mac.prepareMenu = { _, _ in
            _ = stops.stop(session, at: .now)
            return true
        }
        let reply = await call(
            [line("app Notes", .app(name: "Notes")), line("menu File > Save", .menu(path: ["File", "Save"]))],
            engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem?.type == .userStopped)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func likelySecretsInTitlesAndURLsKeepTheirSurroundingText() {
        #expect(
            PrivateText.redact("Scratch https://example.test/a?SESSION=short&view=day&%61pi_key=fake")
                == "Scratch https://example.test/a?SESSION=[redacted]&view=day&%61pi_key=[redacted]")
        #expect(
            PrivateText.redact("Draft eyJhbGciOiJIUzI1NiJ9.abc123.def456 — q1Ax93LM0pR8nC6tsW2JfUi5gVXz")
                == "Draft [redacted] — [redacted]")
        #expect(PrivateText.redact("Project notes — April 2026") == "Project notes — April 2026")
    }

    @Test func selectingAnAppAndFindingInOneBatchPrintsTheMatchesOnce() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let reply = await call(
            [line("app Notes", .app(name: "Notes")), line("find Done", .find(words: "Done"))],
            engine: engine, sessions: sessions
        ).run()
        #expect(reply.problem == nil)
        #expect(reply.output.components(separatedBy: "button Done").count == 2)
        #expect(!reply.output.contains("Shopping"))
        #expect(reply.output.contains("Use paste."))
    }

    @Test func aWindowTitleWithACredentialIsRedactedFromTextAndBlocksCapture() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let title = "Scratch https://example.test/play?token=fake-fixture-value&view=day"
        await engine.listingAlso([
            WindowListing(window: Window(pid: 7, number: 71, title: title), zIndex: 2, onScreen: true)
        ])
        let selected = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        #expect(selected.output.contains("token=[redacted]&view=day"))
        #expect(!selected.output.contains("fake-fixture-value"))
        let shot = await call([line("screenshot", .screenshot(file: nil))], engine: engine, sessions: sessions).run()
        #expect(shot.problem?.type == .screenshotTitleRedacted)
        #expect(shot.screenshot == nil)
    }

    @Test func aBackgroundTextAppendCanBeConfirmedWithoutReadableFocus() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        await engine.clearTextFocus()
        await engine.failing(at: 0, with: .effectUnverified)
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        var mac = MacAccess.calm()
        mac.focus = { _ in .none }
        let typed = line("type and eggs", .type(text: " and eggs"))
        let reply = await call([typed], engine: engine, sessions: sessions, mac: mac).run()
        #expect(reply.problem == nil)
        #expect(reply.output.contains("Milk and eggs"))
        #expect(await engine.inputs == [.type(" and eggs")])
    }

    @Test func aPeerEditAfterAnObservationRequiresFreshState() async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let peer = (
            SessionKey("codex:b"), Agent(name: "Codex", process: ProcessIdentity(pid: 200, startMicroseconds: 1))
        )
        let open = line("app Notes", .app(name: "Notes"))
        let select = line("window Notes", .window(title: "Notes"))
        let edit = line("set 1 Tea", .set(id: ElementID(1), text: "Tea"))
        #expect(await call([open, select], engine: engine, sessions: sessions).run().problem == nil)
        #expect(await call([open], engine: engine, sessions: sessions, peer: peer).run().problem == nil)
        #expect(await call([edit], engine: engine, sessions: sessions).run().problem == nil)
        _ = try await sessions.end(session, agent: agent, at: .now)

        let refused = await call([edit], engine: engine, sessions: sessions, peer: peer).run()
        #expect(refused.problem?.type == .appChanged)
        #expect(refused.output.contains("Tea"))
        #expect(await engine.inputs.count == 1)
        #expect(await call([edit], engine: engine, sessions: sessions, peer: peer).run().problem == nil)
        #expect(await engine.inputs.count == 2)
    }

    /// Calculator's × changes nothing on screen. The click was delivered: the agent gets the state
    /// and a note, never `outcome_unknown`, and a batch goes on.
    @Test func aClickWithNoVisibleEffectRunsAndSaysSoBesideTheState() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let click = line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))

        await engine.failing(at: 0, with: .effectUnverified)
        let unchanged = await call([click], engine: engine, sessions: sessions).run()
        #expect(unchanged.problem == nil)
        #expect(unchanged.ran == [click.text])
        #expect(unchanged.output.contains("No visible change yet after clicking"))
        #expect(unchanged.output.contains("No changes in window"))
        #expect(await engine.inputs.count == 1)

        await engine.changingTitleOnNextInput(to: "Another document")
        await engine.failing(at: 1, with: .effectUnverified)
        let changed = await call([click], engine: engine, sessions: sessions).run()
        #expect(changed.problem == nil)
        #expect(changed.output.contains("Another document"))
        #expect(!changed.output.contains("No visible change"))
        #expect(await engine.inputs.count == 2)
    }

    @Test func aBatchGoesOnAfterAnInputWithNoVisibleEffect() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        let first = line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))
        let second = line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))
        await engine.failing(at: 0, with: .effectUnverified)
        let reply = await call([first, second], engine: engine, sessions: sessions).run()
        #expect(reply.problem == nil)
        #expect(reply.ran == [first.text, second.text])
        #expect(reply.output.contains("No visible change yet after clicking"))
        #expect(await engine.inputs.count == 2)
    }

    /// Only a delivery that may not have happened is `outcome_unknown`.
    @Test func anUncertainDeliveryIsStillOutcomeUnknown() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.failing(at: 0, with: .deliveryUnconfirmed)
        let click = line("click 2", .click(target: .element(id: ElementID(2)), options: Click()))
        let reply = await call([click], engine: engine, sessions: sessions).run()
        #expect(reply.problem?.type == .outcomeUnknown)
        #expect(reply.ran.isEmpty)
    }

    @Test(arguments: [false, true], [false, true])
    func aWebRowThatOnlyGotSelectedSaysItDidNotOpen(advertisesPress: Bool, clickLabel: Bool) async {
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
        #expect(reply.problem == nil)
        #expect(reply.output.contains("Selected it after clicking"))
        #expect(reply.output.contains("did not open it"))
        #expect(reply.output.contains("row (selected)"))
        #expect(await engine.inputs.count == 2)
    }

    @Test(arguments: ["AXMenuItem", "AXPopUpButton", "AXButton"], [false, true])
    func aWebClickWithNoObservedChangeSaysSoEvenWithASuccessfulReceipt(role: String, byPoint: Bool) async {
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
        #expect(unchanged.problem == nil)
        #expect(unchanged.ran == [click.text])
        #expect(unchanged.output.contains("No changes in window"))
        #expect(unchanged.output.contains("No visible change yet after clicking"))
        #expect(await engine.inputs.count == 2)

        let menu = Element(role: "AXMenu", identity: ElementIdentity("menu"), title: "Data actions")
        await engine.showingSheet(
            onInput: 2, Element(role: "AXWebArea", identity: ElementIdentity("page"), children: [control, menu]))
        let changed = await call([click], engine: engine, sessions: sessions).run()
        #expect(changed.problem == nil)
        #expect(changed.ran == [click.text])
        #expect(changed.output.contains("Data actions"))
        #expect(await engine.inputs.count == 3)
    }

    /// A native pop-up can be opened and chosen from in a single call.
    @Test func aMenuAnElementOpensIsChosenFromInTheSameCall() async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let popup = Element(
            role: "AXPopUpButton", identity: ElementIdentity("category"), locator: ElementLocator("category"),
            title: "Category")
        func item(_ title: String) -> Element {
            Element(
                role: "AXMenuItem", identity: ElementIdentity(title), locator: ElementLocator(title), title: title,
                actions: ["AXPick"])
        }
        let menu = Element(
            role: "AXMenu", identity: ElementIdentity("menu"), children: [item("Travel"), item("Office supplies…")])
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(
            onInput: 0,
            Element(role: "AXGroup", identity: ElementIdentity("page"), title: "Controls", children: [popup]))
        _ = await call([line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions)
            .run()
        await engine.showingSheet(
            onInput: 1,
            Element(role: "AXGroup", identity: ElementIdentity("page"), title: "Controls", children: [popup, menu]))

        let choose = line("menu 5 > office supplies", .menu(path: ["5", "office supplies"]))
        let reply = await call([choose], engine: engine, sessions: sessions).run()
        #expect(reply.problem == nil)
        #expect(reply.ran == [choose.text])
        let inputs = await engine.inputs
        #expect(inputs.count == 3)
        // The opener is clicked; the item is picked from the read that showed it.
        #expect(inputs.dropFirst().first == .clickElement(ElementLocator("category"), Click()))
        #expect(inputs.last == .press(ElementLocator("Office supplies…"), action: "AXPick"))

        let missing = await call(
            [line("menu 5 > Food", .menu(path: ["5", "Food"]))], engine: engine, sessions: sessions
        ).run()
        #expect(missing.problem?.type == .menuNotFound)
        #expect(missing.problem?.detail.contains("“Travel”, “Office supplies…”") == true)
        #expect(missing.problem?.detail.contains("computer menu 5 > <item>") == true)
    }

    /// A browser that refuses the closed value write needs the person's help.
    @Test(arguments: [false, true])
    func aWebDropdownNeverOpensItsMenuOrSendsKeys(writeMayHaveRun: Bool) async throws {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        let popup = Element(
            role: "AXPopUpButton", identity: ElementIdentity("category"), locator: ElementLocator("category"),
            title: "Category")
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions).run()
        await engine.showingSheet(
            onInput: 0, Element(role: "AXWebArea", identity: ElementIdentity("page"), children: [popup]))
        _ = await call([line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))], engine: engine, sessions: sessions)
            .run()
        await engine.failing(at: 1, with: writeMayHaveRun ? .deliveryUnconfirmed : .refused(.needsForeground))
        let reply = await call(
            [line("menu 5 > Travel", .menu(path: ["5", "Travel"]))], engine: engine, sessions: sessions
        )
        .run()
        if writeMayHaveRun {
            #expect(reply.problem?.type == .outcomeUnknown)
            #expect(reply.problem?.context["ask"] == nil)
        } else {
            #expect(reply.problem?.type == .waitingForPerson)
            let id = try #require(
                reply.problem?.context["ask"].flatMap { if case .string(let id) = $0 { id } else { nil } })
            #expect(await sessions.ask(id)?.step == "choose “Travel” in “Category”")
        }
        #expect(await Array(engine.inputs.dropFirst()) == [.setValue(ElementLocator("category"), "Travel")])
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

    @Test(arguments: [true, false])
    func typingWithAnUnverifiedReceiptSucceedsWhenTheFocusedValueChanges(focusReadable: Bool) async {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        await engine.failing(at: 0, with: .effectUnverified)
        var mac = MacAccess.calm()
        if focusReadable {
            mac.focus = { _ in
                FocusReading(
                    focused: ("AXTextArea", Rect(x: 0, y: 0, width: 300, height: 100)),
                    selectedText: nil, selected: [], value: await engine.value)
            }
        }
        let reply = await call(
            [line("app Notes", .app(name: "Notes")), line("type tea", .type(text: "tea"))],
            engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem == nil)
        #expect(reply.output.contains("Value: Milktea"))
        #expect(await engine.inputs == [.type("tea")])
        #expect(await engine.treeReads == (focusReadable ? 1 : 2))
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
        #expect(await engine.cursors == ["Claude 1"])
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

    /// Calculator opened behind the person's app, with Stage Manager on: the window server listed
    /// its 232 × 321 window at the 50 × 107 size of its picture in the strip, and the agent was told
    /// Calculator had no open window. A window's own size decides; a helper stays out at its own.
    @Test func aNarrowWindowInStageManagersStripIsStillOneToPick() {
        let strip = WindowListing(
            window: Window(pid: 7, number: 70, title: "", frame: Rect(x: 15, y: 703, width: 50, height: 107)),
            zIndex: 1, onScreen: true)
        let helper = WindowListing(
            window: Window(pid: 7, number: 76, title: "Window", frame: Rect(x: 0, y: 703, width: 89, height: 97)),
            zIndex: 2, onScreen: true)
        let windows = AppFinder.AppWindows(
            all: [strip, helper], owners: [:], accessible: [70, 76],
            frames: [
                70: Rect(x: 263, y: 107, width: 232, height: 321), 76: Rect(x: 100, y: 100, width: 20, height: 20),
            ])
        #expect(windows.listings.map(\.window.number) == [70])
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
            .window
        #expect(window.number == 70 && window.title == "Shopping list")
        let front = try await finder.frontWindow(of: notes, deadline: Deadline(fromNow: .seconds(5)))
        #expect(front?.title == "Shopping list")
    }
}
