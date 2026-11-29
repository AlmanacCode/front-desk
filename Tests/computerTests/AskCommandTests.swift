// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import computer

/// `wait` and `ask`: the agent's two commands of the ask loop, each a call of its own.
struct AskCommandTests {
    @Test(arguments: [
        ("wait", Command.wait(ask: nil, seconds: nil)),
        ("wait a7f3", .wait(ask: "a7f3", seconds: nil)),
        ("wait --for 30m", .wait(ask: nil, seconds: 1_800)),
        ("wait a7f3 --for 90s", .wait(ask: "a7f3", seconds: 90)),
        ("wait --for 45", .wait(ask: nil, seconds: 45)),
        ("wait --for 2h", .wait(ask: nil, seconds: 7_200)),
    ])
    func waitParses(_ line: String, _ expected: Command) throws {
        let parsed = try CommandParser.parse(line).get()
        #expect(parsed.command == expected)
    }

    @Test(arguments: ["wait --for", "wait --for 3h", "wait --for 0", "wait --for ten", "wait a b", "wait --soon"])
    func waitRefusesWhatItCannotRead(_ line: String) {
        #expect(throws: Problem.self) { try CommandParser.parse(line).get() }
    }

    @Test func askTakesAReasonAnElementAndWords() throws {
        let parsed = try CommandParser.parse(
            "ask sign-in --until-gone 91 Google wants your password before it opens the budget."
        ).get()
        #expect(
            parsed.command
                == .ask(
                    reason: .signIn, untilGone: ElementID(91),
                    words: "Google wants your password before it opens the budget."))
        let plain = try CommandParser.parse("ask step Pick the photo you like\\nthen press Done").get()
        #expect(plain.command == .ask(reason: .step, untilGone: nil, words: "Pick the photo you like\nthen press Done"))
    }

    @Test(arguments: [
        "ask", "ask sign-in", "ask front Do it", "ask hurry Now", "ask payment --until-gone x Pay",
        "ask captcha --until-gone 4",
    ])
    func askRefusesWhatItCannotRead(_ line: String) {
        #expect(throws: Problem.self) { try CommandParser.parse(line).get() }
    }

    @Test func waitAndAskStandAloneInABatch() {
        let batch = CommandParser.parseBatch("app Notes\nwait")
        guard case .failure(let problem) = batch else {
            Issue.record("a batch with wait must be refused")
            return
        }
        #expect(problem.detail.contains("`wait` can't be a line in a batch"))
        #expect((try? CommandParser.parseBatch("wait a7f3").get())?.count == 1)
    }

    @Test(arguments: [
        Command.wait(ask: "a7f3", seconds: 1_800), .wait(ask: nil, seconds: nil),
        .ask(reason: .payment, untilGone: ElementID(12), words: "Card details\nplease"),
    ])
    func everyLineReadsBackToItsCommand(_ command: Command) throws {
        #expect(try CommandParser.parse(command.line).get().command == command)
    }

    @Test func waitForSetsItsOwnBudget() {
        let lines = [BatchLine(text: "wait --for 30m", command: .wait(ask: nil, seconds: 1_800))]
        #expect(Timing.waitBudget(lines) == .seconds(1_800))
        #expect(Timing.waitBudget([BatchLine(text: "wait", command: .wait(ask: nil, seconds: nil))]) == nil)
    }

    @Test func helpNamesTheLoop() {
        #expect(HelpText.text.contains("[waiting_for_person]"))
        #expect(HelpText.text.contains("wait [ask] [--for 30m]"))
    }
}
