// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

/// The rewrite that makes each call behave like a line typed into a REPL, through a real runner.
struct RewriteTests {
    @Test func variablesPersistAndANameCanBeDeclaredAgain() async throws {
        let host = try FakeHost()
        _ = await host.evaluate("let a = 1; const b = 2; class Box { size() { return 4 } }")
        let again = await host.evaluate("let a = a + b; const b = 10; class Box { size() { return 5 } }; a + b")
        #expect(again.failure == nil)
        #expect(again.value == .number(13))
        #expect(await host.evaluate("new Box().size()").value == .number(5))
        await host.end()
    }

    @Test func functionsAreHoistedAndKept() async throws {
        let host = try FakeHost()
        #expect(await host.evaluate("twice(4); function twice(n) { return n * 2 }").value == .number(8))
        #expect(await host.evaluate("twice(21)").value == .number(42))
        await host.end()
    }

    @Test func destructuringKeepsItsPattern() async throws {
        let host = try FakeHost()
        let evaluation = await host.evaluate(
            "const {x, y: [z], ...rest} = {x: 1, y: [2], q: 3}; let w; [x, z, rest.q, w]")
        #expect(evaluation.value == .array([.number(1), .number(2), .number(3), .null]))
        await host.end()
    }

    @Test func awaitWorksAtTheTopLevelAndChangesNothing() async throws {
        let host = try FakeHost()
        #expect(await host.evaluate("const five = await Promise.resolve(5); five").value == .number(5))
        #expect(await host.evaluate("let sum = 0; for await (const n of [1, 2]) sum += n; sum").value == .number(3))
        let notes = await host.evaluate("const notes = await computer.app(\"Notes\"); await notes.click(3)")
        #expect(notes.failure == nil)
        #expect(notes.calls.count == 2)
        await host.end()
    }

    @Test func theFinalExpressionIsTheValue() async throws {
        let host = try FakeHost()
        #expect(await host.evaluate("1; 2; \"three\"").value == .string("three"))
        #expect(await host.evaluate("let declared = 4").value == nil)
        #expect(await host.evaluate("if (declared > 3) return \"early\"\n\"late\"").value == .string("early"))
        #expect(await host.evaluate("undefined").ending?.valueText == nil)
        await host.end()
    }

    @Test func errorLinesAreLinesOfTheCode() async throws {
        let host = try FakeHost()
        let thrown = await host.evaluate("let ok = 1\n\nnothing.here")
        #expect(thrown.failure?.line == 3)
        #expect(thrown.failure?.source == "nothing.here")
        #expect(thrown.thrown?.hasPrefix("ReferenceError") == true)
        let inFunction = await host.evaluate("function broken() {\n  return missing.value\n}\nbroken()")
        #expect(inFunction.failure?.line == 2)
        await host.end()
    }

    @Test func syntaxErrorsSayWhereAndRunNothing() async throws {
        let host = try FakeHost()
        let evaluation = await host.evaluate("computer.app(\"Notes\")\n\nlet x = ;")
        #expect(evaluation.failure?.cause == .syntax(message: "Unexpected token"))
        #expect(evaluation.failure?.line == 3)
        #expect(evaluation.calls.isEmpty)
        await host.end()
    }

    @Test func whatWasAssignedBeforeAnErrorIsKept() async throws {
        let host = try FakeHost()
        _ = await host.evaluate("let kept = 1\nthrow new Error(\"stop here\")")
        #expect(await host.evaluate("kept").value == .number(1))
        await host.end()
    }
}
