// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Foundation
import Wire

@testable import Host

/// The host's side of a real runner, played by a test: it sends code and answers each call with a
/// script of its own. JavaScriptCore needs no permission, so this runs anywhere, CI included.
struct FakeHost {
    /// `.build/debug/Script`, which SwiftPM builds for these tests.
    static let runnerPath = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appending(path: ".build/debug/Script")

    let runner: Runner
    let answer: @Sendable (ScriptCall) -> ScriptAnswer

    init(
        executable: URL = runnerPath,
        answer: @escaping @Sendable (ScriptCall) -> ScriptAnswer = FakeHost.notes
    ) throws {
        runner = try Runner(executable: executable)
        self.answer = answer
    }

    /// What one evaluation did.
    struct Evaluation {
        var calls: [ScriptCall] = []
        var console: [String] = []
        var ending: ScriptEnding?

        var value: JSONValue? { ending?.value }
        var failure: ScriptFailure? { ending?.failure }
        var problem: Problem? {
            guard case .problem(let problem) = failure?.cause else { return nil }
            return problem
        }
        var thrown: String? {
            guard case .thrown(let description) = failure?.cause else { return nil }
            return description
        }
    }

    func evaluate(_ code: String) async -> Evaluation {
        var evaluation = Evaluation()
        guard await runner.send(.evaluate(code: code)) else { return evaluation }
        while let line = await runner.next() {
            switch line {
            case .call(let call):
                evaluation.calls.append(call)
                guard await runner.send(.answer(answer: answer(call))) else { return evaluation }
            case .console(let text):
                evaluation.console.append(text)
            case .finished(let ending):
                evaluation.ending = ending
                return evaluation
            }
        }
        return evaluation
    }

    func end() async {
        await runner.end()
    }

    static let notesApp = ScriptApp(pid: 7, name: "Notes", bundleId: "com.apple.Notes")

    static let doneButton = ScriptElement(
        id: 3, role: "button", title: "Done", description: "", value: "", placeholder: "", help: "", settable: false,
        states: [], actions: [], parent: 0, depth: 1, line: "button Done")

    /// A host with one app, Notes, whose state is one line.
    @Sendable static func notes(_ call: ScriptCall) -> ScriptAnswer {
        switch call.operation {
        case .command(.app, let emit): .done(value: .app(app: notesApp), printed: emit)
        case .command(.state, let emit): .done(value: .text(text: "Window \"Notes\" in Notes."), printed: emit)
        case .find, .waitFor, .elements: .done(value: .elements(elements: [doneButton]), printed: false)
        case .command(.click(.element(ElementID(99)), _), _):
            .failed(
                problem: Problem(
                    .elementGone, detail: "Element 99 no longer exists in Notes, so your command did not run."))
        default: .done(value: .none, printed: false)
        }
    }
}
