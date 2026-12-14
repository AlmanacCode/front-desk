// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Testing
import Wire

/// The `computer` object, the context's globals and printing, through a real runner.
struct RunnerTests {
    @Test func theContextHasNoFilesNetworkModulesOrProcesses() async throws {
        let host = try FakeHost()
        let names = ["require", "fetch", "XMLHttpRequest", "WebSocket", "process", "Deno", "Bun", "module"]
        let evaluation = await host.evaluate("[\(names.map { "typeof \($0)" }.joined(separator: ", "))]")
        #expect(evaluation.value == .array(names.map { _ in .string("undefined") }))
        let imported = await host.evaluate("await import(\"fs\")")
        #expect(imported.thrown != nil)
        await host.end()
    }

    @Test func duplicateTitlesKeepSeparateWindowHandles() async throws {
        let host = try FakeHost { call in
            if call.operation == .windowHandles {
                let rows = [71, 72].map { JSONValue.object(["id": .number(Double($0)), "title": .string("Inbox")]) }
                return .done(value: .json(value: .array(rows), text: ""), printed: false)
            }
            return FakeHost.notes(call)
        }
        let result = await host.evaluate(
            """
            const root = computer.app("Notes")
            const windows = root.windowHandles()
            windows[1].app.state()
            windows[0].app.state()
            root.state()
            windows[1].app.state()
            """)
        #expect(result.failure == nil)
        #expect(result.calls.dropFirst(2).map { $0.app?.windowNumber } == [72, 71, nil, 72])
        await host.end()
    }

    @Test func timersThrowAScriptError() async throws {
        let host = try FakeHost()
        for timer in ["setTimeout", "setInterval", "setImmediate"] {
            let evaluation = await host.evaluate("\n\(timer)(() => 1, 10)")
            #expect(evaluation.problem?.type == .scriptError)
            #expect(evaluation.problem?.detail.hasPrefix("\(timer) isn't available in computer js") == true)
            #expect(evaluation.problem?.detail.contains("at line 2") == true)
            #expect(evaluation.calls.isEmpty)
        }
        let caught = await host.evaluate("let type\ntry { setTimeout(() => 1) } catch (e) { type = e.type }\ntype")
        #expect(caught.value == .string("script_error"))
        await host.end()
    }

    @Test func microtasksSettleAtTheEndOfACall() async throws {
        let host = try FakeHost()
        let evaluation = await host.evaluate(
            "const order = []\nPromise.resolve().then(() => order.push(\"micro\"))\norder.push(\"sync\")\nawait null\norder"
        )
        #expect(evaluation.value == .array([.string("sync"), .string("micro")]))
        let never = await host.evaluate("await new Promise(() => {})")
        #expect(never.failure?.cause == .unsettled)
        await host.end()
    }

    @Test func aFailedCallIsAComputerErrorWithItsType() async throws {
        let host = try FakeHost()
        let caught = await host.evaluate(
            "const notes = computer.app(\"Notes\")\n"
                + "let seen\ntry { notes.click(99) } catch (e) {\n"
                + "  seen = [e.name, e.type, e.category, e.effect, e instanceof ComputerError]\n}\nseen")
        #expect(
            caught.value
                == .array([
                    .string("ComputerError"), .string("element_gone"), .string("conflict"), .string("none"),
                    .bool(true),
                ]))
        let uncaught = await host.evaluate("\nnotes.click(99)")
        #expect(uncaught.problem?.type == .elementGone)
        #expect(uncaught.failure?.line == 2)
        #expect(uncaught.failure?.source == "notes.click(99)")
        await host.end()
    }

    @Test func wrongArgumentsNeverReachTheHost() async throws {
        let host = try FakeHost()
        _ = await host.evaluate("const notes = computer.app(\"Notes\")")
        let cases = [
            "notes.click(\"Save\")": "app.click needs an element ID, an element or [x, y] as argument 1",
            "notes.set([1, 2], \"x\")": "app.set needs an element ID or an element as argument 1",
            "notes.click(3, {button: \"right\"})": "app.click has no option “button”",
            "notes.key(\"Hyper_L\")": "Unknown key “Hyper_L”",
            "notes.scroll(3, \"sideways\")": "app.scroll takes a direction",
            "notes.click(3, {clickCount: 3})": "A triple click works only on [x, y]",
            "notes.menu(\"File >\")": "app.menu takes the menu items",
            "computer.run({tabId:'missing',close:true})": "Use a valid tab ID",
            "computer.run({tabId:1.5,close:true})": "Use a valid tab ID",
            "computer.run({profile:42,close:true})": "Use a browser profile",
            "computer.tab(1e50)": "computer.tab(tabId)",
            "computer.open(\"Notes\")": nil,
        ]
        for (code, detail) in cases {
            let evaluation = await host.evaluate(code)
            #expect(evaluation.calls.isEmpty, "\(code) reached the host")
            if let detail {
                #expect(evaluation.problem?.type == .invalidCommand, "\(code)")
                #expect(
                    evaluation.problem?.detail.hasPrefix(detail) == true, "\(code): \(evaluation.problem?.detail ?? "")"
                )
            } else {
                #expect(evaluation.thrown?.hasPrefix("TypeError") == true)
            }
        }
        await host.end()
    }

    @Test func nativeControlsTakeIDsCapturedFromTextWithoutGuessingAtKeyboardArguments() async throws {
        let host = try FakeHost()
        let result = await host.evaluate(
            #"""
            const notes = cua.getApp("Notes")
            const id = /^(\d+)/.exec("44 text field")[1]
            notes.setValue(id, "0012")
            notes.click({id: "0"})
            notes.typeText("44")
            """#)
        #expect(result.failure == nil)
        #expect(
            result.calls.dropFirst().map(\.operation) == [
                .command(command: .set(id: ElementID(44), text: "0012"), emit: true),
                .command(command: .click(target: .element(id: ElementID(0)), options: Click()), emit: true),
                .command(command: .type(text: "44"), emit: true),
            ])
        for code in [
            #"notes.typeText("44", "55")"#, #"notes.set("04", "x")"#, #"notes.click("-1")"#,
            #"notes.click("4.0")"#, #"notes.click("1e2")"#, #"notes.click("1000000000000")"#,
        ] {
            let refused = await host.evaluate(code)
            #expect(refused.problem?.type == .invalidCommand)
            #expect(refused.calls.isEmpty)
        }
        await host.end()
    }

    @Test func callsBecomeTheCommandsALineWouldRun() async throws {
        let host = try FakeHost()
        let evaluation = await host.evaluate(
            """
            const notes = computer.app("Notes", {emit: false})
            const done = notes.find("Done")[0]
            notes.click(done, {mouseButton: "right", clickCount: 2, key: "super+shift"})
            notes.click([10, 20.5])
            notes.typeText("a\\nb")
            notes.pressKey("super+s Return")
            notes.scroll(done, "down", 3)
            notes.selectText(4, "milk", {prefix: "Buy ", selectionType: "cursor_after"})
            notes.performSecondaryAction(done, "Raise")
            notes.menu(["File", "Save As…"])
            notes.getAXState({disableDiffing: true, emit: false})
            """)
        let lines = evaluation.calls.compactMap { call -> String? in
            guard case .command(let command, _) = call.operation else { return nil }
            return command.line
        }
        #expect(
            lines == [
                "app Notes", "click 3 --right --double --with super+shift", "click 10,20.5", "type a\\nb",
                "key super+s Return", "scroll 3 down 3", "select 4 milk --prefix Buy  --after", "action 3 Raise",
                "menu File > Save As…", "state --full",
            ])
        #expect(evaluation.calls.dropFirst().allSatisfy { $0.app == FakeHost.notesApp })
        #expect(evaluation.calls.first?.app == nil)
        await host.end()
    }

    @Test func codexNamesAreTheSameFunctions() async throws {
        let host = try FakeHost()
        let evaluation = await host.evaluate(
            """
            const app = computer.getApp("Notes")
            const pairs = [[app.getScreenshot, app.screenshot], [app.setValue, app.set], [app.typeText, app.type],
              [app.pressKey, app.key], [app.selectText, app.select], [app.performSecondaryAction, app.action],
              [computer.getApp, computer.app], [computer.listApps, computer.apps]]
            pairs.every(([a, b]) => a === b)
            """)
        #expect(evaluation.value == .bool(true))
        await host.end()
    }

    @Test func aliasesCarryAnAppAcrossEvaluations() async throws {
        let preview = ScriptApp(pid: 37, name: "Preview", bundleId: "com.apple.preview")
        let host = try FakeHost { call in
            switch call.operation {
            case .command(.app, _): .done(value: .app(app: preview), printed: true)
            case .command(.state, _): .done(value: .text(text: "Document preview"), printed: false)
            default: .done(value: .none, printed: false)
            }
        }
        let first = await host.evaluate(#"const page = await cua.getApp("Preview"); page.click(4);"#)
        #expect(first.failure == nil)
        #expect(
            first.calls == [
                ScriptCall(app: nil, operation: .command(command: .app(name: "Preview"), emit: true)),
                ScriptCall(
                    app: preview,
                    operation: .command(
                        command: .click(target: .element(id: ElementID(4)), options: Click()), emit: true)),
            ])
        let second = await host.evaluate("const tree = await page.getAXState({emit: false}); nodeRepl.write(tree)")
        #expect(second.failure == nil)
        #expect(second.console == ["Document preview"])
        await host.end()
    }

    @Test func consolePrintsAsTheOutputRulesSay() async throws {
        let host = try FakeHost()
        let evaluation = await host.evaluate(
            """
            const notes = computer.app("Notes")
            const done = notes.find("Done")[0]
            console.log("found", done, {id: done.id}, [1, "two"])
            console.info(notes)
            console.log(notes.state())
            console.log(new TypeError("bad"))
            console.log([])
            notes.state()
            """)
        #expect(
            evaluation.console == [
                "found button Done {\"id\":3} 1\ntwo", "{\"name\":\"Notes\",\"bundleId\":\"com.apple.Notes\"}",
                "TypeError: bad", "[]",
            ])
        #expect(evaluation.ending?.valueText == nil)
        #expect(evaluation.value == .string("Window \"Notes\" in Notes."))
        await host.end()
    }

    @Test func aRunawayConsoleIsCutAtOneMegabyte() async throws {
        let host = try FakeHost()
        let evaluation = await host.evaluate("for (let i = 0; i < 30000; i++) console.log(\"x\".repeat(100))")
        let bytes = evaluation.console.reduce(0) { $0 + $1.utf8.count + 1 }
        #expect(bytes < 1_100_000)
        #expect(evaluation.console.last?.hasPrefix("Your code printed more than 1 MB") == true)
        await host.end()
    }

    @Test func elementsArePlainData() async throws {
        let host = try FakeHost()
        let evaluation = await host.evaluate(
            "const notes = computer.app(\"Notes\")\nconst [done] = notes.elements()\n"
                + "done.title = \"changed\";\n[Object.keys(done).join(), done.parent, JSON.stringify(notes)]")
        #expect(
            evaluation.value
                == .array([
                    .string(
                        "id,role,title,description,value,placeholder,help,identifier,settable,states,actions,parent,depth,line"
                    ),
                    .number(0), .string("{\"name\":\"Notes\",\"bundleId\":\"com.apple.Notes\"}"),
                ]))
        await host.end()
    }

    @Test func tabFindReturnsElementObjectsThatWorkWithClickAndFill() async throws {
        let host = try FakeHost { call in
            switch call.operation {
            case .browser(.selectTab, _, _):
                .done(
                    value: .json(
                        value: .object(["tabId": .number(42), "profileId": .string("work")]),
                        text: "Tab 42: Covered CA (https://apply.coveredca.com)"), printed: true)
            case .browser(.find, _, _):
                .done(
                    value: .json(
                        value: .array([
                            .object([
                                "id": .number(103_048),
                                "role": .string("link"),
                                "title": .string("Enrollment Dashboard"),
                                "description": .string(""),
                                "value": .string(""),
                                "placeholder": .null,
                                "help": .null,
                                "identifier": .null,
                                "settable": .bool(false),
                                "states": .array([]),
                                "actions": .array([]),
                                "parent": .null,
                                "depth": .number(1),
                                "line": .string("  103048 link \"Enrollment Dashboard\""),
                            ])
                        ]),
                        text: "  103048 link \"Enrollment Dashboard\""),
                    printed: false)
            default:
                .done(value: .json(value: .null, text: "ok"), printed: true)
            }
        }
        let evaluation = await host.evaluate(
            """
            const t = cua.getTab({tabId:42, profileId:"work", url:"https://apply.coveredca.com"})
            const enroll = t.find("Enrollment Dashboard")[0]
            t.click(enroll)
            t.fill(enroll, "94107")
            ;[enroll.id, enroll.line, t.elements().length]
            """)
        #expect(evaluation.failure == nil)
        #expect(
            evaluation.calls.first
                == ScriptCall(
                    app: nil,
                    operation: .browser(action: .selectTab(tabID: 42, profile: nil), emit: true, profileKey: "work")))
        #expect(
            evaluation.value
                == .array([
                    .number(103_048),
                    .string("  103048 link \"Enrollment Dashboard\""),
                    .number(1),
                ]))
        #expect(
            evaluation.calls.contains(
                ScriptCall(
                    app: nil,
                    operation: .browser(
                        action: .click(tabID: 42, target: .element(id: ElementID(103_048)), options: Click()),
                        emit: true, profileKey: "work"))))
        #expect(
            evaluation.calls.contains(
                ScriptCall(
                    app: nil,
                    operation: .browser(
                        action: .set(tabID: 42, id: ElementID(103_048), text: "94107"),
                        emit: true, profileKey: "work"))))
        await host.end()
    }
}
