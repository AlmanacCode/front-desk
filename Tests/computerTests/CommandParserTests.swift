// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import computer

struct KeyNameTests {
    /// The key examples Codex's own documentation gives, then the ones agents use most.
    @Test(arguments: [
        ("a", KeyChord(key: .character("a"))),
        ("Return", KeyChord(key: .named(.return))),
        ("Tab", KeyChord(key: .named(.tab))),
        ("super+c", KeyChord(modifiers: [.command], key: .character("c"))),
        ("Up", KeyChord(key: .named(.up))),
        ("KP_0", KeyChord(key: .character("0"))),
        ("ctrl+shift+Tab", KeyChord(modifiers: [.control, .shift], key: .named(.tab))),
        ("Page_Down", KeyChord(key: .named(.pageDown))),
        ("Escape", KeyChord(key: .named(.escape))),
        ("BackSpace", KeyChord(key: .named(.backspace))),
        ("Delete", KeyChord(key: .named(.forwardDelete))),
        ("F5", KeyChord(key: .named(.f5))),
        ("space", KeyChord(key: .named(.space))),
        ("cmd+s", KeyChord(modifiers: [.command], key: .character("s"))),
        ("command+shift+g", KeyChord(modifiers: [.command, .shift], key: .character("g"))),
        ("option+Left", KeyChord(modifiers: [.option], key: .named(.left))),
        ("alt+F4", KeyChord(modifiers: [.option], key: .named(.f4))),
        ("Control_L+a", KeyChord(modifiers: [.control], key: .character("a"))),
        ("A", KeyChord(modifiers: [.shift], key: .character("a"))),
        ("super+A", KeyChord(modifiers: [.command, .shift], key: .character("a"))),
        ("plus", KeyChord(modifiers: [.shift], key: .character("="))),
        ("super+plus", KeyChord(modifiers: [.command, .shift], key: .character("="))),
        ("question", KeyChord(modifiers: [.shift], key: .character("/"))),
        ("comma", KeyChord(key: .character(","))),
        ("+", KeyChord(modifiers: [.shift], key: .character("="))),
        ("KP_Enter", KeyChord(key: .named(.return))),
        ("KP_Add", KeyChord(modifiers: [.shift], key: .character("="))),
        ("shift", KeyChord(key: .modifier(.shift))),
        ("Next", KeyChord(key: .named(.pageDown))),
    ])
    func xdotoolNames(_ name: String, _ chord: KeyChord) throws {
        #expect(try KeyNames.parse(name).get() == [chord])
    }

    @Test func severalChordsArePressedInTurn() throws {
        #expect(
            try KeyNames.parse("Down Down Return").get() == [
                KeyChord(key: .named(.down)), KeyChord(key: .named(.down)), KeyChord(key: .named(.return)),
            ])
    }

    @Test(arguments: ["Hyper_L", "super+", "s+super", "ctrl++", "Insert"])
    func unknownNamesAreRefused(_ name: String) {
        guard case .failure = KeyNames.parse(name) else {
            Issue.record("\(name) parsed")
            return
        }
    }
}

struct CommandParserTests {
    private func command(_ line: String) throws -> Command {
        try CommandParser.parse(line).get().command
    }

    private func problem(_ line: String) -> Problem? {
        guard case .failure(let problem) = CommandParser.parse(line) else { return nil }
        return problem
    }

    @Test func textIsEverythingAfterOneSpaceExactly() throws {
        #expect(try command("type  two spaces ") == .type(text: " two spaces "))
        #expect(try command("type \"quoted\"; not a separator") == .type(text: "\"quoted\"; not a separator"))
        #expect(
            try command("set 19 Groceries\\n\\nBuy milk\\t!\\\\")
                == .set(id: ElementID(19), text: "Groceries\n\nBuy milk\t!\\"))
        #expect(try command("paste a\\qb") == .paste(text: "a\\qb"))
    }

    @Test func readsAndTargets() throws {
        #expect(try command("app Google Chrome") == .app(name: "Google Chrome"))
        #expect(try command("apps") == .apps)
        #expect(try command("window Trip ideas") == .window(title: "Trip ideas"))
        #expect(try command("state") == .state(full: false, screenshot: false))
        #expect(try command("state --full --screenshot") == .state(full: true, screenshot: true))
        #expect(try command("find download oct") == .find(words: "download oct"))
        #expect(try command("screenshot") == .screenshot(file: nil))
        #expect(try command("screenshot --out shot.jpg") == .screenshot(file: "shot.jpg"))
    }

    @Test func clicks() throws {
        #expect(try command("click 12") == .click(target: .element(id: ElementID(12)), options: Click()))
        #expect(
            try command("click 640,210 --double")
                == .click(target: .point(at: ScreenshotPoint(x: 640, y: 210)), options: Click(count: 2)))
        #expect(
            try command("click 12 --right")
                == .click(target: .element(id: ElementID(12)), options: Click(button: .right)))
        #expect(
            try command("click 3 --with super+shift")
                == .click(target: .element(id: ElementID(3)), options: Click(modifiers: [.command, .shift])))
        #expect(
            try command("click 10.5,20 --count 3")
                == .click(target: .point(at: ScreenshotPoint(x: 10.5, y: 20)), options: Click(count: 3)))
        #expect(problem("click 12 --count 3")?.type == .invalidCommand)
        #expect(problem("click twelve")?.type == .invalidCommand)
        #expect(problem("click 12 --with hyper")?.type == .invalidCommand)
    }

    @Test func otherActions() throws {
        #expect(try command("key super+s Return").description.contains("key"))
        #expect(
            try command("scroll 7 down 2") == .scroll(target: .element(id: ElementID(7)), direction: .down, pages: 2))
        #expect(
            try command("scroll 100,200 up")
                == .scroll(target: .point(at: ScreenshotPoint(x: 100, y: 200)), direction: .up, pages: 1))
        #expect(
            try command("drag 100,200 400,200")
                == .drag(from: ScreenshotPoint(x: 100, y: 200), to: ScreenshotPoint(x: 400, y: 200)))
        #expect(try command("action 7 Scroll To Visible") == .action(id: ElementID(7), name: "Scroll To Visible"))
        #expect(try command("menu File > Save As…") == .menu(path: ["File", "Save As…"]))
        #expect(
            try command("select 2 Buy milk --after --prefix Then")
                == .select(id: ElementID(2), text: "Buy milk", selection: Selection(placement: .after, prefix: "Then")))
        #expect(problem("scroll 7 sideways")?.type == .invalidCommand)
        #expect(problem("menu File >")?.type == .invalidCommand)
        #expect(problem("set 4")?.type == .invalidCommand)
    }

    @Test func unknownCommandsSuggestTheRightOne() throws {
        let detail = try #require(problem("tap 12")).detail
        #expect(
            detail
                == "Unknown command “tap”, so nothing ran. Did you mean `click`? Run `computer --help` to see all commands."
        )
        #expect(
            problem("end")?.detail == "`end` can't be a line in a batch, so nothing ran. Run `computer end` on its own."
        )
    }

    @Test func batchesSkipBlankLinesAndCommentsAndNameTheBadLine() throws {
        let lines = try CommandParser.parseBatch("# fill it\nset 31 Thanks, on it!\n\nkey Return\n").get()
        #expect(lines.map(\.text) == ["set 31 Thanks, on it!", "key Return"])
        guard case .failure(let problem) = CommandParser.parseBatch("click 1\nfrobnicate\nclick 2") else {
            Issue.record("a bad batch parsed")
            return
        }
        #expect(problem.detail.hasPrefix("Line 2: Unknown command “frobnicate”"))
        #expect(problem.context["line"] == .number(2))
    }
}

extension Command {
    fileprivate var description: String { String(describing: self) }
}

/// `open` takes a web address; an app name is what `app` takes.
struct OpenCommandTests {
    @Test func aWebAddressOpensAPage() throws {
        let parsed = try CommandParser.parse("open https://example.com/a?b=c").get()
        #expect(parsed.command == .open(url: "https://example.com/a?b=c"))
        #expect(parsed.command.line == "open https://example.com/a?b=c")
    }

    @Test(arguments: ["open Notes", "open file:///etc/hosts", "open example.com"])
    func anythingElseIsRefusedWithTheRightCommand(_ line: String) {
        guard case .failure(let problem) = CommandParser.parse(line) else {
            Issue.record("\(line) parsed")
            return
        }
        #expect(problem.type == .invalidCommand)
        #expect(problem.detail.contains("computer app"))
    }

    @Test func aBareOpenShowsAnExample() {
        guard case .failure(let problem) = CommandParser.parse("open") else {
            Issue.record("bare open parsed")
            return
        }
        #expect(problem.detail.contains("computer open https://example.com"))
    }
}
