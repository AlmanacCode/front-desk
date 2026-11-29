// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import Core

/// An input method (Japanese, Chinese, Korean…) composes key presses into its own text, in an app
/// behind as much as in front: the agent's text goes in by an exact insert, never as keys.
struct InputMethodTests {
    private let agent = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("claude:ime")

    private func call(_ lines: [BatchLine], engine: ScriptedEngine, sessions: Sessions, mac: MacAccess) -> Call {
        Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .claudeCode, deadline: Deadline(fromNow: .seconds(30)), lines: lines),
            engine: engine, sessions: sessions, mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")))
    }

    private func line(_ text: String, _ command: Command) -> BatchLine { BatchLine(text: text, command: command) }

    private func japanese() async -> (ScriptedEngine, Sessions, MacAccess) {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = MacAccess.calm()
        mac.macState = { MacState(screen: .unlocked, secureInput: .off, inputMethod: "Hiragana") }
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions, mac: mac).run()
        return (engine, sessions, mac)
    }

    @Test func typedTextIsAnExactInsert() async {
        let (engine, sessions, mac) = await japanese()
        let reply = await call(
            [line("type konnichiwa", .type(text: "konnichiwa"))], engine: engine, sessions: sessions, mac: mac
        )
        .run()
        #expect(reply.problem == nil)
        #expect(await engine.inputs.last == .insert("konnichiwa"))
    }

    /// A field that takes no insert gets no keys either: they would come out as the input method's text.
    @Test func aFieldWithoutAnInsertTypesNothing() async {
        let (engine, sessions, mac) = await japanese()
        await engine.refusingInserts()
        let typed = await call([line("type hi", .type(text: "hi"))], engine: engine, sessions: sessions, mac: mac).run()
        #expect(typed.problem?.type == .inputBlocked)
        #expect(typed.problem?.detail.contains("Hiragana") == true)
        let pasted = await call([line("paste hi", .paste(text: "hi"))], engine: engine, sessions: sessions, mac: mac)
            .run()
        #expect(pasted.problem?.type == .inputBlocked)
        #expect(await engine.inputs.allSatisfy { if case .type = $0 { false } else { true } })
    }

    /// Keys are not text: Return, arrows and shortcuts go as they always do.
    @Test func keysStillGoAsKeys() async {
        let (engine, sessions, mac) = await japanese()
        let chord = KeyChord(key: .named(.return))
        _ = await call([line("key Return", .key(chords: [chord]))], engine: engine, sessions: sessions, mac: mac).run()
        #expect(await engine.inputs.last == .key(chord))
    }
}
