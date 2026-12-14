// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

@testable import computer

struct InvocationTests {
    @Test func pdfPathIsAnAttachmentAndNeverJavaScript() throws {
        let path = "/tmp/a #1 'quoted'.pdf"
        let code = "computer.pdf()"
        let inline = try Invocation.parse(["js", "--pdf", path, code]).get()
        let stdin = try Invocation.parse(["js", "--pdf", path], batch: code).get()
        #expect(inline.command == .evaluate(code, pdf: path))
        #expect(inline == stdin)
        let output = "/tmp/Final #1.pdf"
        let save = try Invocation.parse(["js", "--pdf", path, "--pdf-output", output], batch: code).get()
        #expect(save.command == .evaluate(code, pdf: path, pdfOutput: output))
        #expect(throws: Problem.self) { try Invocation.parse(["js", "--pdf-output", output, code]).get() }
        #expect(throws: Problem.self) {
            try Invocation.parse(["js", "--pdf", path, "--pdf-output", "new.pdf", code]).get()
        }
        #expect(throws: Problem.self) { try Invocation.parse(["js", "--pdf", path, "--pdf", output, code]).get() }
        #expect(throws: Problem.self) { try Invocation.parse(["js", "--pdf", "relative.pdf", code]).get() }
    }

    @Test(arguments: [[], ["--help"], ["doctor", "--help"], ["js", "--help"], ["js", "-h"], ["-h"]])
    func printsHelp(_ arguments: [String]) throws {
        #expect(try Invocation.parse(arguments).get().command == .help)
    }

    @Test func parsesDoctorWithJSONAnywhere() throws {
        #expect(try Invocation.parse(["doctor"]).get() == Invocation(command: .doctor, json: false))
        #expect(try Invocation.parse(["--json", "doctor"]).get() == Invocation(command: .doctor, json: true))
    }

    @Test func parsesEndAndRefusesArguments() throws {
        #expect(try Invocation.parse(["end"]).get() == Invocation(command: .end, json: false))
        guard case .failure(let problem) = Invocation.parse(["end", "now"]) else {
            Issue.record("end took an argument")
            return
        }
        #expect(problem.type == .invalidCommand)
    }

    @Test func anUnknownCommandIsInvalidAndNamesIt() {
        guard case .failure(let problem) = Invocation.parse(["tap", "12"]) else {
            Issue.record("tap parsed")
            return
        }
        #expect(problem.type == .invalidCommand)
        #expect(problem.detail.contains("“tap”"))
        #expect(problem.exitStatus == 64)
    }

    @Test func aCommandIsOneRunAndABatchComesFromStdin() throws {
        let one = try Invocation.parse(["--json", "click", "12", "--double"]).get()
        #expect(
            one
                == Invocation(
                    command: .run([
                        BatchLine(
                            text: "click 12 --double",
                            command: .click(target: .element(id: ElementID(12)), options: Click(count: 2)))
                    ]), json: true))
        let typed = try Invocation.parse(["type", "--json"]).get()
        #expect(
            typed
                == Invocation(
                    command: .run([BatchLine(text: "type --json", command: .type(text: "--json"))]), json: false))
        let batch = try Invocation.parse([], batch: "app Notes\nkey super+n\n").get()
        guard case .run(let lines) = batch.command else {
            Issue.record("no batch")
            return
        }
        #expect(lines.map(\.text) == ["app Notes", "key super+n"])
    }

    @Test func helpListsOnlyWorkingCommandsAndTheExitStatuses() {
        #expect(HelpText.text.contains("click <id|x,y>"))
        #expect(HelpText.text.contains("js <code>"))
        #expect(HelpText.text.contains("doctor"))
        #expect(HelpText.text.contains("  end              release your apps when your task is done"))
        #expect(HelpText.text.contains("81 the user stopped you"))
    }
}

struct AgentShellTests {
    @Test func callBudgetsStayInsideEachShellsLimit() {
        #expect(Timing.callBudget(for: .codex) < .seconds(10))
        #expect(Timing.callBudget(for: .claudeCode) < .seconds(120))
        #expect(Timing.callBudget(for: .antigravity) == Timing.callBudget(for: .claudeCode))
        #expect(Timing.callBudget(for: .other) == Timing.callBudget(for: .codex))
    }

    @Test func browserBudgetsHonorExplicitWaitsAndParallelRuns() {
        let parallel = BrowserAction.parallel(
            profile: nil,
            tasksJSON: #"[{"url":"https://a.test","steps":[{"op":"waitFor","text":"DOB","timeoutMs":15000}]}]"#)
        #expect(Timing.browserBudget(for: parallel, shell: .other) >= .seconds(27))
        #expect(Timing.browserBudget(for: parallel, shell: .other) <= .seconds(110))

        let tx = BrowserAction.transaction(
            tabID: nil, profile: nil, url: "https://a.test", foreground: false, closeAfter: true,
            stepsJSON: #"[{"op":"waitFor","text":"Ready","timeoutMs":20000}]"#)
        #expect(Timing.browserBudget(for: tx, shell: .other) >= .seconds(34))
        #expect(Timing.browserBudget(for: .listTabs(profile: nil), shell: .other) == Timing.callBudget(for: .other))
    }
}

struct AppInstallTests {
    @Test func findsTheAppThreeLevelsAboveTheCLI() throws {
        let root = FileManager.default.temporaryDirectory.appending(path: "AppInstallTests-\(UUID().uuidString)")
        defer { _ = try? FileManager.default.removeItem(at: root) }
        let app = root.appending(path: "Front Desk Dev.app")
        let contents = app.appending(path: "Contents")
        try FileManager.default.createDirectory(
            at: contents.appending(path: "Helpers"), withIntermediateDirectories: true)
        let plist = ["CFBundleIdentifier": "com.usealmanac.computeruse.dev", "CFBundlePackageType": "APPL"]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: contents.appending(path: "Info.plist"))

        let found = try #require(AppInstall.enclosing(contents.appending(path: "Helpers/computer")))
        #expect(found.bundleID == "com.usealmanac.computeruse.dev")
        #expect(found.bundle.lastPathComponent == "Front Desk Dev.app")
    }

    @Test func aCLIOutsideAnAppHasNone() {
        #expect(AppInstall.enclosing(URL(filePath: "/usr/local/bin/computer")) == nil)
    }
}

struct OutputTests {
    @Test func aProblemIsOneLineWithItsType() {
        let problem = Problem(.userStopped, detail: "The user stopped you, so your command did not run.")
        #expect(
            Output(json: false).line(for: problem)
                == "error: The user stopped you, so your command did not run. [user_stopped]")
    }

    @Test func withJSONAProblemIsTheWholeRFC9457Object() throws {
        let problem = Problem(.screenLocked, detail: "The Mac is locked.", instance: "urn:uuid:x")
        let line = Output(json: true).line(for: problem)
        let decoded = try WireCoding.decode(Problem.self, from: Data(line.utf8))
        #expect(decoded == problem)
        #expect(line.contains("\"category\":\"unavailable\""))
    }

    @Test func debugBuildsHonourTheSessionOverrideForTests() {
        #expect(Build.isDebug)
    }
}

struct ScriptInvocationTests {
    @Test func codeIsTheArgumentOrStdin() throws {
        #expect(
            try Invocation.parse(["js", "computer.app(\"Notes\")"]).get()
                == Invocation(command: .evaluate("computer.app(\"Notes\")"), json: false))
        #expect(
            try Invocation.parse(["--json", "js"], batch: "let a = 1\n").get()
                == Invocation(command: .evaluate("let a = 1\n"), json: true))
        // After `js` everything is code, `--json` included.
        #expect(try Invocation.parse(["js", "--json"]).get().command == .evaluate("--json"))
        #expect(try Invocation.parse(["js", "--reset"]).get() == Invocation(command: .forget, json: false))
    }

    @Test func emptyOrOversizedCodeRunsNothing() {
        for (arguments, stdin) in [
            (["js"], nil), (["js", " "], nil), (["js"], String(repeating: "x", count: 100_001)),
        ] {
            guard case .failure(let problem) = Invocation.parse(arguments, batch: stdin) else {
                Issue.record("\(arguments) parsed")
                continue
            }
            #expect(problem.type == .invalidCommand)
        }
    }

    @Test func jsIsNotABatchLine() {
        guard case .failure(let problem) = Invocation.parse([], batch: "app Notes\njs 1 + 1") else {
            Issue.record("js parsed in a batch")
            return
        }
        #expect(
            problem.detail == "Line 2: `js` can't be a line in a batch, so nothing ran. Run `computer js` on its own.")
    }

    @Test func helpTeachesCodeMode() {
        for words in ["js --reset", "computer.app(name)", "app.find(words)", "{emit: false}", "getAXState", ".type"] {
            #expect(HelpText.text.contains(words))
        }
    }
}

/// Code mode lists the actions that ran as command lines; each must parse back to its command.
struct CommandLineTests {
    @Test(arguments: [
        "app TextEdit", "apps", "window Draft 2", "state", "state --full --screenshot", "find Save As", "screenshot",
        "click 12", "click 100,200.5 --right --count 3", "click 4 --double --with super+shift", "set 4 a\\nb\\\\c",
        "type Buy milk\\n", "paste Dear Sam,\\n\\nThanks.", "key super+s ctrl+shift+Tab Return BackSpace Page_Down F5",
        "key shift+a", "scroll 7 down 2", "scroll 10,20 up", "drag 1,2 3,4", "select 2 milk --prefix Buy  --after",
        "select 2 Sam --suffix , --before", "action 7 Raise", "menu File > Save As…",
    ])
    func everyLineReadsBackToItsCommand(_ text: String) throws {
        let command = try CommandParser.parse(text).get().command
        #expect(try CommandParser.parse(command.line).get().command == command)
    }
}
