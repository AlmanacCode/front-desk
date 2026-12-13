// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// "Your keyboard stays yours": every input is measured, a keyboard an input moved is given back
/// and reported, and a panel drawn by another process takes direct Accessibility actions.
/// The person's app is pid 1 (window 10), and Notes is pid 7.
struct KeyboardTests {
    private let agent = Agent(name: "Codex", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("codex:a")
    private let clock = ManualClock()
    private let notesPID: Int32 = 7
    private let savePanel: Int32 = 51

    private func sessions() -> Sessions {
        Sessions(stops: StopSwitch(file: nil, now: clock.now), protection: ProtectedApps(ownBundleIDs: []))
    }

    private func run(
        _ lines: [BatchLine], engine: ScriptedEngine, sessions: Sessions, keyboard: FakeKeyboard,
        user: FakeUser? = nil
    ) async -> RunReply {
        var mac = (user ?? FakeUser(clock: clock)).mac
        mac.keyboard = keyboard.keyboard
        return await Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .claudeCode, deadline: Deadline(fromNow: .seconds(600)), lines: lines),
            engine: engine, sessions: sessions, mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock.clock
        ).run()
    }

    private func line(_ text: String, _ command: Command) -> BatchLine { BatchLine(text: text, command: command) }
    private var openNotes: [BatchLine] { [line("app Notes", .app(name: "Notes"))] }
    private var keyEnd: [BatchLine] { [line("key End", .key(chords: [KeyChord(modifiers: [], key: .named(.end))]))] }

    // The decision itself.

    @Test func theVerdictComparesWhereKeyPressesGoBeforeAndAfter() {
        let notes: Set<Int32> = [notesPID]
        func verdict(
            _ before: KeyboardFocus, _ after: KeyboardFocus, acted: Bool = false, clicked: Bool = false
        )
            -> KeyboardVerdict
        {
            KeyboardVerdict.of(before: before, after: after, targets: notes, personActed: acted, personClicked: clicked)
        }
        let person = KeyboardFocus(front: 1, holder: 1, window: 10)
        // The incident: the front app never changed; Notes's Save panel service took the key focus,
        // while the person was typing.
        let panel = KeyboardFocus(front: 1, holder: 51, window: 10, ownerApp: notesPID)
        #expect(verdict(person, person) == .kept)
        let userNotes = KeyboardFocus(front: notesPID, holder: notesPID, window: 70)
        let sibling = KeyboardFocus(front: notesPID, holder: notesPID, window: 71)
        #expect(verdict(userNotes, sibling) == .taken(by: notesPID))
        #expect(verdict(userNotes, sibling, acted: true, clicked: true) == .movedByPerson)
        #expect(verdict(person, panel, acted: true) == .taken(by: 51))
        #expect(verdict(person, KeyboardFocus(front: 1, holder: notesPID)) == .taken(by: notesPID))
        // Notes activated itself in answer to the input.
        #expect(verdict(person, KeyboardFocus(front: notesPID, holder: notesPID)) == .taken(by: notesPID))
        // The person's own click into Notes, or their switch to it, is theirs.
        #expect(verdict(person, panel, acted: true, clicked: true) == .movedByPerson)
        #expect(verdict(person, KeyboardFocus(front: notesPID, holder: notesPID), acted: true) == .movedByPerson)
        // Their ⌘Space into Spotlight, or another app's prompt, is not the input's doing.
        #expect(verdict(person, KeyboardFocus(front: 1, holder: 60), acted: true) == .movedByPerson)
        #expect(verdict(person, KeyboardFocus(front: 2, holder: 2)) == .movedByPerson)
        var returned = person
        returned.returns = 1
        returned.lastReturn = .personActed
        #expect(verdict(person, returned, acted: true) == .returnedMeanwhile(.personActed))
        // Unreadable readings prove nothing.
        #expect(verdict(KeyboardFocus(front: nil), panel) == .kept)
    }

    // Rule 1: focus moved during an input → given back at once, reported, never a success.

    @Test func anInputThatTakesTheKeyboardGivesItBackAndFails() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard)
        await engine.during { keyboard.taken(by: savePanel, startedBy: notesPID) }
        let reply = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(reply.problem?.type == .keyboardReturned)
        #expect(reply.problem?.effect == .unknown)
        #expect(reply.problem?.category == .outcomeUnknown)
        #expect(keyboard.givenBack.count == 1)
        #expect(keyboard.givenBack.first?.to.holder == 1)
        #expect(keyboard.givenBack.first?.why == .input)
        #expect(keyboard.focus.holder == 1)
        // The app's next key would take the keyboard again: it is refused, and nothing is sent.
        await engine.during {}
        let next = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard)
        // Only in front now: the person is asked, and nothing is sent.
        #expect(next.problem?.type == .waitingForPerson)
        #expect(await engine.inputs == [.key(KeyChord(modifiers: [], key: .named(.end)))])
    }

    @Test func aKeyboardThatCouldNotBeGivenBackSaysSo() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard)
        keyboard.givingBackFails()
        await engine.during { keyboard.taken(by: savePanel, startedBy: notesPID) }
        let reply = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(reply.problem?.type == .keyboardReturned)
        #expect(reply.problem?.detail.contains("asked the user to click their own window") == true)
    }

    /// The incident's order: the panel took the keyboard while the window was being made key, and
    /// the engine then refused. Nothing was sent, and the keyboard still comes back.
    @Test func aRefusedInputThatMovedTheKeyboardStillGivesItBack() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard)
        await engine.failing(at: 0, with: .refused(.notReachable))
        await engine.during { keyboard.taken(by: savePanel, startedBy: notesPID) }
        let reply = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(reply.problem?.type == .keyboardReturned)
        #expect(reply.problem?.effect == Problem.Effect.none)
        #expect(keyboard.givenBack.count == 1)
    }

    @Test func aMoveIntoSomethingElseOfThePersonsIsLeftAlone() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard, user: user)
        // ⌘Space during the input: Spotlight (60) has the keyboard, Notes never did.
        await engine.during { [clock] in
            user.types(in: 1, at: [clock.now])
            keyboard.taken(by: 60, startedBy: nil)
        }
        let reply = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard, user: user)
        #expect(reply.problem == nil)
        #expect(keyboard.givenBack.isEmpty)
    }

    @Test func thePersonsOwnSwitchIsLeftAlone() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        let user = FakeUser(clock: clock)
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard, user: user)
        await engine.during { [clock] in
            user.types(in: 2, at: [clock.now])
            keyboard.personSwitched(to: 2)
        }
        let reply = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard, user: user)
        #expect(reply.problem == nil)
        #expect(keyboard.givenBack.isEmpty)
    }

    /// One place measures every input: each verb reads the keyboard before it, with its app.
    @Test func everyVerbIsMeasured() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard)
        let point = ScreenshotPoint(x: 10, y: 10)
        let verbs: [Command] = [
            .click(target: .element(id: ElementID(2)), options: Click()),
            .click(target: .point(at: point), options: Click()),
            .set(id: ElementID(1), text: "Eggs"),
            .type(text: "x"),
            .paste(text: "y"),
            .key(chords: [KeyChord(modifiers: [.command], key: .character("b"))]),
            .scroll(target: .element(id: ElementID(1)), direction: .down, pages: 1),
            .drag(from: point, to: ScreenshotPoint(x: 20, y: 20)),
            .select(id: ElementID(1), text: "Eggs", selection: Selection()),
            .action(id: ElementID(0), name: "raise"),
            .menu(path: ["Edit", "Copy"]),
        ]
        for verb in verbs {
            let before = keyboard.targets.count
            let reply = await run([line("verb", verb)], engine: engine, sessions: sessions, keyboard: keyboard)
            #expect(reply.problem == nil, "\(verb)")
            #expect(keyboard.targets.count == before + 1, "\(verb)")
            #expect(keyboard.targets.last == [notesPID], "\(verb)")
        }
    }

    // Rule 2: a panel another process draws would take the keyboard: its keys are refused.

    @Test func remotePanelActionsKeepTheKeyboardAndUntargetedKeysAreRefused() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard)
        keyboard.remotePanel(in: notesPID)
        let reply = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(reply.problem?.type == .waitingForPerson)
        #expect(await engine.inputs.isEmpty)
        let reads = keyboard.targets.count
        let actions = await run(
            [
                line("set 1 Eggs", .set(id: ElementID(1), text: "Eggs")),
                line("click 2", .click(target: .element(id: ElementID(2)), options: Click())),
            ], engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(actions.problem == nil)
        #expect(await engine.inputs.count == 2)
        #expect(keyboard.targets.count == reads + 2)
        #expect(keyboard.givenBack.isEmpty)
    }

    @Test(arguments: ["AXPopUpButton", "AXMenuButton"], [false, true])
    func remoteMenuOpenersCannotTakeTheKeyboard(_ role: String, choose: Bool) async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard)
        keyboard.remotePanel(in: notesPID)
        let popup = Element(
            role: role, identity: ElementIdentity("where"), locator: ElementLocator("where"), title: "Where",
            actions: ["AXShowMenu"])
        await engine.showingSheet(
            onInput: 0,
            Element(role: "AXGroup", identity: ElementIdentity("panel"), title: "Controls", children: [popup]))
        _ = await run(
            [line("set 1 Milk", .set(id: ElementID(1), text: "Milk"))],
            engine: engine, sessions: sessions, keyboard: keyboard)
        let route =
            choose
            ? line("menu 5 > tmp", .menu(path: ["5", "tmp"]))
            : line("click 5", .click(target: .element(id: ElementID(5)), options: Click()))
        let reply = await run([route], engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(reply.problem?.type == .waitingForPerson)
        #expect(await engine.inputs.count == 1)
    }

    // Rule 3: the person's typing reaching the app during an input is reported.

    @Test func aReturnMeanwhileByThePersonsInputIsReported() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard)
        await engine.during { keyboard.keeperReturned(.personActed) }
        let reply = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(reply.problem?.type == .userActing)
        #expect(reply.problem?.effect == .unknown)
    }

    @Test func agentsWaitAfterThePersonTookTheirKeyboardBack() async {
        let engine = ScriptedEngine()
        let sessions = sessions()
        let keyboard = FakeKeyboard()
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard)
        await sessions.pause(holding: [notesPID], at: clock.now)
        let paused = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(paused.problem?.type == .userActing)
        #expect(await engine.inputs.isEmpty)
        clock.advance(Timing.keyboardPause)
        let later = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(later.problem == nil)
    }

    // Rule 4: Stop while a call is in flight.

    @Test func aCallEndedByStopIsUserStopped() async {
        let engine = ScriptedEngine()
        let stops = StopSwitch(file: nil, now: clock.now)
        let sessions = Sessions(stops: stops, protection: ProtectedApps(ownBundleIDs: []))
        let keyboard = FakeKeyboard()
        _ = await run(openNotes, engine: engine, sessions: sessions, keyboard: keyboard)
        await engine.failing(at: 0, with: .cancelled)
        await engine.during { [clock] in _ = stops.stopAll(at: clock.now) }
        let reply = await run(keyEnd, engine: engine, sessions: sessions, keyboard: keyboard)
        #expect(reply.problem?.type == .userStopped)
    }
}
