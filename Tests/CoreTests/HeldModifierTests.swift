// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire
import os

@testable import Core

/// An app reads the person's held modifiers while it handles the agent's input, so the input waits
/// for them to let go.
struct HeldModifierTests {
    private let agent = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("claude:held")

    private func call(
        _ lines: [BatchLine], engine: ScriptedEngine, sessions: Sessions, mac: MacAccess, clock: CallClock = .continuous
    ) -> Call {
        Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .claudeCode, deadline: Deadline(fromNow: .seconds(30)), lines: lines),
            engine: engine, sessions: sessions, mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")),
            clock: clock)
    }

    private func line(_ text: String, _ command: Command) -> BatchLine { BatchLine(text: text, command: command) }

    private func setUp(held: OSAllocatedUnfairLock<Bool>) async -> (ScriptedEngine, Sessions, MacAccess) {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = MacAccess.calm()
        mac.macState = { MacState(screen: .unlocked, secureInput: .off, modifiersHeld: held.withLock { $0 }) }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions, mac: mac).run()
        return (engine, sessions, mac)
    }

    @Test func anInputWaitsForThePersonToLetGo() async {
        let held = OSAllocatedUnfairLock(initialState: true)
        let (engine, sessions, mac) = await setUp(held: held)
        let release = Task {
            try await Task.sleep(for: .milliseconds(300))
            held.withLock { $0 = false }
        }
        let started = ContinuousClock.now
        let reply = await call(
            [line("key Return", .key(chords: [KeyChord(key: .named(.return))]))], engine: engine,
            sessions: sessions, mac: mac
        ).run()
        _ = try? await release.value
        #expect(reply.problem == nil)
        #expect(ContinuousClock.now - started >= .milliseconds(250))
        #expect(await engine.inputs.last == .key(KeyChord(key: .named(.return))))
    }

    @Test func aModifierHeldThroughTheWaitSendsNothing() async {
        let held = OSAllocatedUnfairLock(initialState: true)
        let (engine, sessions, mac) = await setUp(held: held)
        let before = await engine.inputs.count
        let reply = await call(
            [line("click 1", .click(target: .element(id: ElementID(1)), options: Click()))], engine: engine,
            sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem?.type == .userActing)
        #expect(await engine.inputs.count == before)
    }

    @Test func dialogCommandsYieldToTypingButOrdinaryWorkDoesNot() async {
        let clock = ManualClock()
        let (engine, sessions, original) = await setUp(held: OSAllocatedUnfairLock(initialState: false))
        var mac = original
        mac.lastKeyDown = { clock.start }
        let export = line("menu File > Export…", .menu(path: ["File", "Export…"]))
        let edit = line("menu Edit > Select All", .menu(path: ["Edit", "Select All"]))
        let first = await call([edit], engine: engine, sessions: sessions, mac: mac, clock: clock.clock).run()
        #expect(first.problem == nil)
        #expect(clock.now == clock.start)
        let second = await call([export], engine: engine, sessions: sessions, mac: mac, clock: clock.clock).run()
        #expect(second.problem == nil)
        #expect(clock.now - clock.start == Timing.dialogTypingGap)
        #expect(await engine.inputs == [.menu(["Edit", "Select All"]), .menu(["File", "Export…"])])
    }

    @Test func aNewKeyDuringMenuPreparationPreventsDelivery() async {
        let clock = ManualClock()
        let (engine, sessions, original) = await setUp(held: OSAllocatedUnfairLock(initialState: false))
        var mac = original
        let key = OSAllocatedUnfairLock<ContinuousClock.Instant?>(initialState: nil)
        mac.lastKeyDown = { key.withLock { $0 } }
        mac.prepareMenu = { _, _ in
            key.withLock { $0 = clock.now }
            return true
        }
        let export = line("menu File > Export...", .menu(path: ["File", "Export..."]))
        let reply = await call([export], engine: engine, sessions: sessions, mac: mac, clock: clock.clock).run()
        #expect(reply.problem?.type == .userActing)
        #expect(await engine.inputs.isEmpty)
    }

    @Test func sustainedTypingDefersOpenWithoutWaitingIndefinitely() async {
        let clock = ManualClock()
        let (engine, sessions, original) = await setUp(held: OSAllocatedUnfairLock(initialState: false))
        var mac = original
        mac.lastKeyDown = { clock.now }
        let open = line("key super+o", .key(chords: [KeyChord(modifiers: [.command], key: .character("o"))]))
        let reply = await call([open], engine: engine, sessions: sessions, mac: mac, clock: clock.clock).run()
        #expect(reply.problem?.type == .userActing)
        #expect(clock.now - clock.start <= Timing.heldModifierWait)
        #expect(await engine.inputs.isEmpty)
    }
}
