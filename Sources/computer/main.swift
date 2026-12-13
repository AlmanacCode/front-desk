// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

let enteredAt = CLITrace.now()

// A host that dies mid-reply must end this command with a Problem, not a signal.
signal(SIGPIPE, SIG_IGN)

let environment = ProcessInfo.processInfo.environment
let shell = AgentShell(environment: environment)
let deadline = Deadline(fromNow: Timing.callBudget(for: shell))
let arguments = Array(CommandLine.arguments.dropFirst())
// A batch, or the code for `js`, arrives on stdin, so stdin is read only when no command (or `js`
// alone) is named and it is not a terminal.
let names = arguments.filter { !$0.hasPrefix("-") }
let asksForHelp = arguments.contains("--help") || arguments.contains("-h")
let jsArguments = arguments.drop(while: { $0 == "--json" })
let readsPDFCode =
    jsArguments.first == "js" && (jsArguments.count == 3 || jsArguments.count == 5)
    && stride(from: 1, to: jsArguments.count, by: 2).allSatisfy {
        ["--pdf", "--pdf-output"].contains(jsArguments[jsArguments.startIndex + $0])
    }
let readsStdin = !asksForHelp && (names.isEmpty || readsPDFCode || (names == ["js"] && !arguments.contains("--reset")))
let batch: String? =
    readsStdin && isatty(STDIN_FILENO) == 0
    ? String(decoding: FileHandle.standardInput.readDataToEndOfFile(), as: UTF8.self) : nil
let session = SessionKey.fromEnvironment(environment, allowOverride: Build.isDebug)

let parsed = Invocation.parse(arguments, batch: batch.flatMap { $0.isEmpty ? nil : $0 })
if CLITrace.enabled {
    let parse = CLITrace.microseconds(since: enteredAt, until: CLITrace.now())
    CLITrace.emit("entry \(enteredAt) ns; setup-and-parse \(parse) us")
}
switch parsed {
case .failure(let problem):
    exit(Output(json: arguments.first == "--json").fail(problem))
case .success(let invocation):
    let output = Output(json: invocation.json)
    switch invocation.command {
    case .help:
        output.text(HelpText.text)
    case .doctor:
        exit(await Doctor(output: output, shell: shell, deadline: deadline).run())
    case .setup:
        exit(await SetupCommand(output: output, shell: shell, deadline: deadline).run())
    case .end:
        exit(await End(output: output, shell: shell, deadline: deadline, session: session).run())
    case .run(let lines):
        let budget = Timing.waitBudget(lines).map { Deadline(fromNow: $0) } ?? deadline
        exit(await Run(output: output, shell: shell, deadline: budget, session: session, lines: lines).run())
    case .evaluate(let code, let pdf, let pdfOutput):
        exit(
            await Script(output: output, shell: shell, session: session).evaluate(
                code, deadline: deadline, pdf: pdf, pdfOutput: pdfOutput))
    case .mcp:
        exit(await MCPServer.run(shell: shell, session: session))
    case .forget:
        exit(await Script(output: output, shell: shell, session: session).forget(deadline: deadline))
    case .browser(let action):
        let budget = Deadline(fromNow: Timing.browserBudget(for: action, shell: shell))
        exit(
            await BrowserCommand(output: output, shell: shell, deadline: budget, session: session, action: action)
                .run())
    case .browserBatch(let steps):
        let budget = Deadline(fromNow: Timing.browserBatchBudget(for: steps, shell: shell))
        exit(
            await BrowserCommand.runBatch(
                output: output, shell: shell, deadline: budget, session: session, steps: steps))
    }
}
