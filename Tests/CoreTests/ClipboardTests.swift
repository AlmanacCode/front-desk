// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire
import os

@testable import Core

/// A clipboard in memory, with a change count like the general pasteboard's.
final class FakeClipboard: Sendable {
    private struct State {
        var items: [[String: Data]] = []
        var count = 0
        var restores = 0
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    init(text: String? = nil) {
        if let text { write(text) }
    }

    /// An app (or the person) copying `text`.
    func write(_ text: String) {
        state.withLock {
            $0.items = [["public.utf8-plain-text": Data(text.utf8)]]
            $0.count += 1
        }
    }

    /// The count moves with the content unchanged: another process's late reading of it, or a
    /// rewrite of the same items.
    func bump() { state.withLock { $0.count += 1 } }

    var text: String? {
        state.withLock { $0.items.first?["public.utf8-plain-text"].map { String(decoding: $0, as: UTF8.self) } }
    }

    var restores: Int { state.withLock { $0.restores } }

    var clipboard: Clipboard {
        Clipboard(
            count: { [self] in state.withLock { $0.count } },
            keep: { [self] in ClipboardContents(items: state.withLock { $0.items }) },
            restore: { [self] contents in
                state.withLock {
                    $0.items = contents.items
                    $0.count += 1
                    $0.restores += 1
                }
                return true
            },
            text: { [self] in text })
    }
}

@Suite struct ClipboardTests {
    private let agent = Agent(name: "Claude Code", process: ProcessIdentity(pid: 100, startMicroseconds: 1))
    private let session = SessionKey("claude:clipboard")

    private func call(_ lines: [BatchLine], engine: ScriptedEngine, sessions: Sessions, mac: MacAccess) -> Call {
        Call(
            session: session, agent: agent,
            request: RunRequest(
                session: session, shell: .claudeCode, deadline: Deadline(fromNow: .seconds(30)), lines: lines),
            engine: engine, sessions: sessions, mac: mac, instructions: AppInstructions(texts: [:]),
            files: SessionFiles(folder: FileManager.default.temporaryDirectory.appending(path: "cu-tests-\(UUID())")))
    }

    private func line(_ text: String, _ command: Command) -> BatchLine { BatchLine(text: text, command: command) }

    private func setUp(_ clipboard: FakeClipboard) async -> (ScriptedEngine, Sessions, MacAccess) {
        let engine = ScriptedEngine()
        let sessions = Sessions(stops: StopSwitch(file: nil, now: .now), protection: ProtectedApps(ownBundleIDs: []))
        var mac = MacAccess.calm()
        mac.clipboard = clipboard.clipboard
        _ = await call([line("app Notes", .app(name: "Notes"))], engine: engine, sessions: sessions, mac: mac).run()
        return (engine, sessions, mac)
    }

    private static let copy = KeyChord(modifiers: [.command], key: .character("c"))
    private static let paste = KeyChord(modifiers: [.command], key: .character("v"))

    /// ⌘C in the agent's app: the person's clipboard is theirs again at once, and the agent is told
    /// its copy is kept for its own paste.
    @Test func anAgentsCopyLeavesThePersonsClipboardAsItWas() async {
        let clipboard = FakeClipboard(text: "the person's own copy")
        let (engine, sessions, mac) = await setUp(clipboard)
        await engine.during { clipboard.write("agent text") }
        let reply = await call(
            [line("key cmd+c", .key(chords: [Self.copy]))], engine: engine, sessions: sessions, mac: mac
        )
        .run()
        #expect(reply.problem == nil)
        #expect(clipboard.text == "the person's own copy")
        #expect(clipboard.restores == 1)
        #expect(reply.output.contains("The app copied 10 characters"))
    }

    /// The agent's paste after its copy puts in what it copied, by an insert, and never the person's
    /// clipboard, which holds the person's copy again.
    @Test func theAgentsPasteTakesItsOwnCopy() async {
        let clipboard = FakeClipboard(text: "secret of the person's")
        let (engine, sessions, mac) = await setUp(clipboard)
        await engine.during { clipboard.write("agent text") }
        _ = await call([line("key cmd+c", .key(chords: [Self.copy]))], engine: engine, sessions: sessions, mac: mac)
            .run()
        let pasted = await call(
            [line("key cmd+v", .key(chords: [Self.paste]))], engine: engine, sessions: sessions, mac: mac
        )
        .run()
        #expect(pasted.problem == nil)
        #expect(await engine.inputs.last == .insert("agent text"))
        let menu = await call(
            [line("menu Edit > Paste", .menu(path: ["Edit", "Paste"]))], engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(menu.problem == nil)
        #expect(await engine.inputs.last == .insert("agent text"))
        #expect(clipboard.text == "secret of the person's")
    }

    /// The agent's copy stands while the clipboard still holds the person's own content, even when
    /// its change count moved without the content changing.
    @Test func theAgentsCopyStandsWhileThePersonsClipboardIsUnchanged() async {
        let clipboard = FakeClipboard(text: "the person's own copy")
        let (engine, sessions, mac) = await setUp(clipboard)
        await engine.during { clipboard.write("agent text") }
        _ = await call([line("key cmd+c", .key(chords: [Self.copy]))], engine: engine, sessions: sessions, mac: mac)
            .run()
        clipboard.bump()
        _ = await call([line("key cmd+v", .key(chords: [Self.paste]))], engine: engine, sessions: sessions, mac: mac)
            .run()
        #expect(await engine.inputs.last == .insert("agent text"))
    }

    /// Once the person copies something new, the agent's paste is theirs again: an agent asked to
    /// paste what the person copied must not put in its own earlier copy.
    @Test func thePersonsNewCopyWinsOverTheAgentsOldOne() async {
        let clipboard = FakeClipboard(text: "older")
        let (engine, sessions, mac) = await setUp(clipboard)
        await engine.during { clipboard.write("agent text") }
        _ = await call([line("key cmd+c", .key(chords: [Self.copy]))], engine: engine, sessions: sessions, mac: mac)
            .run()
        clipboard.write("the person's new copy")
        _ = await call([line("key cmd+v", .key(chords: [Self.paste]))], engine: engine, sessions: sessions, mac: mac)
            .run()
        #expect(await engine.inputs.last == .key(Self.paste))
    }

    /// Without a copy of its own, the agent's ⌘V is an ordinary key: the person may have asked it to
    /// paste what they copied.
    @Test func aPasteWithoutAnAgentCopyIsAKey() async {
        let clipboard = FakeClipboard(text: "the person's own copy")
        let (engine, sessions, mac) = await setUp(clipboard)
        _ = await call([line("key cmd+v", .key(chords: [Self.paste]))], engine: engine, sessions: sessions, mac: mac)
            .run()
        #expect(await engine.inputs.last == .key(Self.paste))
    }

    /// A file or a picture is pasted only from the clipboard itself: its copy stays there for the
    /// agent's paste, and both the agent and Recently say the person's clipboard changed.
    @Test func aCopyOfAFileStaysOnTheClipboardAndIsTold() async {
        let clipboard = FakeClipboard(text: "mine")
        let (engine, sessions, mac) = await setUp(clipboard)
        var withFiles = mac
        withFiles.clipboard.text = { nil }
        await engine.during { clipboard.write("Report.pdf") }
        let reply = await call(
            [line("key cmd+c", .key(chords: [Self.copy]))], engine: engine, sessions: sessions, mac: withFiles
        ).run()
        #expect(reply.problem == nil)
        #expect(clipboard.restores == 0)
        #expect(reply.output.contains("not text"))
        let pasted = await call(
            [line("key cmd+v", .key(chords: [Self.paste]))], engine: engine, sessions: sessions, mac: withFiles
        ).run()
        #expect(pasted.problem == nil)
        #expect(await engine.inputs.last == .key(Self.paste))
    }

    /// The person at work during the copy may have copied something themselves: their clipboard is
    /// left as it is rather than put back to an older one, and both the agent and Recently are told.
    @Test func whileThePersonWorksTheClipboardIsLeftAndTold() async {
        let clipboard = FakeClipboard(text: "older")
        var (engine, sessions, mac) = await setUp(clipboard)
        mac.lastUserInputAnywhere = { UserInput(at: .now, typing: true) }
        await engine.during { clipboard.write("newer") }
        let reply = await call(
            [line("key cmd+c", .key(chords: [Self.copy]))], engine: engine, sessions: sessions, mac: mac
        )
        .run()
        #expect(clipboard.restores == 0)
        #expect(clipboard.text == "newer")
        #expect(reply.output.contains("left it as it is"))
    }

    /// Edit > Copy is a copy too.
    @Test func aMenuCopyIsKeptApart() async {
        let clipboard = FakeClipboard(text: "mine")
        let (engine, sessions, mac) = await setUp(clipboard)
        await engine.during { clipboard.write("agent's") }
        let reply = await call(
            [line("menu Edit > Copy", .menu(path: ["Edit", "Copy"]))], engine: engine, sessions: sessions, mac: mac
        ).run()
        #expect(reply.problem == nil)
        #expect(clipboard.text == "mine")
    }

    /// A click that is not a copy but still wrote the clipboard (a page's copy button) is told: there
    /// was nothing kept to put back.
    @Test func anyOtherInputThatWritesTheClipboardIsTold() async {
        let clipboard = FakeClipboard(text: "mine")
        let (engine, sessions, mac) = await setUp(clipboard)
        await engine.during { clipboard.write("from a copy button") }
        let reply = await call(
            [line("key Return", .key(chords: [KeyChord(key: .named(.return))]))], engine: engine, sessions: sessions,
            mac: mac
        ).run()
        #expect(reply.output.contains("This also changed the person's clipboard"))
        #expect(clipboard.restores == 0)
    }

    /// A copy that writes nothing (nothing was selected) leaves the clipboard and says nothing.
    @Test func aCopyThatWritesNothingChangesNothing() async {
        let clipboard = FakeClipboard(text: "mine")
        let (engine, sessions, mac) = await setUp(clipboard)
        let reply = await call(
            [line("key cmd+c", .key(chords: [Self.copy]))], engine: engine, sessions: sessions, mac: mac
        )
        .run()
        #expect(reply.problem == nil)
        #expect(clipboard.restores == 0)
        #expect(!reply.output.contains("clipboard"))
    }

    @Test func copiesAreKnownByChordAndMenu() {
        let state = SessionState()
        #expect(Call.copies(.key(Self.copy), in: state, window: nil))
        #expect(Call.copies(.key(KeyChord(modifiers: [.command], key: .character("x"))), in: state, window: nil))
        let shifted = KeyChord(modifiers: [.command, .shift], key: .character("c"))
        #expect(!Call.copies(.key(shifted), in: state, window: nil))
        #expect(!Call.copies(.key(Self.paste), in: state, window: nil))
        #expect(Call.copies(.menu(["Edit", "Cut"]), in: state, window: nil))
        #expect(!Call.copies(.menu(["Edit", "Copy Style"]), in: state, window: nil))
    }
}
