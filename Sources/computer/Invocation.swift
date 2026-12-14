// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// What one run of `computer` asks for, parsed from its arguments and, for a batch, its stdin.
struct Invocation: Equatable {
    let command: Kind
    /// `--json`: print results and Problems as JSON.
    let json: Bool

    enum Kind: Equatable {
        case help
        case doctor
        case end
        case setup
        case mcp
        /// One command from the arguments, or a batch from stdin.
        case run([BatchLine])
        /// `js <code>`, or `js` with the code on stdin.
        case evaluate(String, pdf: String? = nil, pdfOutput: String? = nil)
        /// `js --reset`.
        case forget
        /// `browsers`, `tabs`, or `tab ...`.
        case browser(BrowserAction)
        /// Multi-line heredoc batch of browser commands (`tab ...`, optional `end`).
        case browserBatch([BrowserBatchStep])
    }

    /// `computer` alone (with nothing on stdin) and `--help` print help. For `js`, `stdin` is the code
    /// when no code follows the word. `--json` and `--help` are
    /// read before the command; after it, only commands that take no text read them, so
    /// `computer type --json` types "--json".
    static func parse(_ arguments: [String], batch: String? = nil) -> Result<Invocation, Problem> {
        var words = arguments
        var json = false
        var help = false
        while let first = words.first, first.hasPrefix("-") {
            switch first {
            case "--json": json = true
            case "--help", "-h": help = true
            default:
                return .failure(
                    CommandParser.invalid(
                        "Unknown option “\(first)”, so nothing ran. Run `computer --help` to see all commands."))
            }
            words.removeFirst()
        }
        if !takesText(words.first) {
            json = json || words.contains("--json")
            help = help || words.contains("--help") || words.contains("-h")
            words.removeAll { $0 == "--json" || $0 == "--help" || $0 == "-h" }
        }
        if help { return .success(Invocation(command: .help, json: json)) }
        guard let verb = words.first else {
            guard let batch else { return .success(Invocation(command: .help, json: json)) }
            if BrowserCommand.isBrowserBatch(batch) {
                return BrowserCommand.parseBatch(batch).map { Invocation(command: .browserBatch($0), json: json) }
            }
            return CommandParser.parseBatch(batch).map { Invocation(command: .run($0), json: json) }
        }
        switch verb {
        case "doctor", "end", "setup", "mcp":
            guard words.count == 1 else {
                return .failure(
                    CommandParser.invalid(
                        "`\(verb)` takes no arguments, so nothing ran. Run `computer \(verb)` on its own."))
            }
            let kind: Kind =
                switch verb {
                case "doctor": .doctor
                case "end": .end
                case "setup": .setup
                default: .mcp
                }
            return .success(Invocation(command: kind, json: json))
        case "js":
            return script(Array(words.dropFirst()), stdin: batch).map { Invocation(command: $0, json: json) }
        case "browsers", "tabs", "tab", "parallel", "skill", "jev":
            return BrowserCommand.parse(verb: verb, args: Array(words.dropFirst())).map {
                Invocation(command: .browser($0), json: json)
            }
        default:
            return CommandParser.parse(words.joined(separator: " ")).map {
                Invocation(command: .run([$0]), json: json)
            }
        }
    }

    /// Commands whose last argument is free text, where `--json` may be the text itself.
    private static func takesText(_ verb: String?) -> Bool {
        verb.map {
            [
                "set", "type", "paste", "find", "action", "app", "window", "menu", "select", "ask", "js", "tab",
                "parallel", "skill", "jev",
            ].contains($0)
        }
            == true
    }

    /// The code is the words after `js`, as the shell split them, joined again; one quoted argument
    /// is the usual form.
    private static func script(_ words: [String], stdin: String?) -> Result<Kind, Problem> {
        if words == ["--help"] || words == ["-h"] { return .success(.help) }
        if words == ["--reset"] { return .success(.forget) }
        var words = words
        var pdf: String?
        var pdfOutput: String?
        while let flag = words.first, flag == "--pdf" || flag == "--pdf-output" {
            guard words.count >= 2, words[1].hasPrefix("/") else {
                return .failure(CommandParser.invalid("Use computer js --pdf /absolute/file.pdf 'computer.pdf()'."))
            }
            if flag == "--pdf", pdf == nil {
                pdf = words[1]
            } else if flag == "--pdf-output", pdfOutput == nil {
                pdfOutput = words[1]
            } else {
                return .failure(CommandParser.invalid("Supply only one input and one output PDF per call."))
            }
            words.removeFirst(2)
        }
        guard pdfOutput == nil || pdf != nil else {
            return .failure(CommandParser.invalid("Attach a PDF with --pdf before saving a copy."))
        }
        let code = words.isEmpty ? stdin : words.joined(separator: " ")
        guard let code, !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .failure(
                CommandParser.invalid(
                    "`js` needs code, so nothing ran. Example: computer js 'computer.app(\"Notes\")', or the code "
                        + "on stdin."))
        }
        guard code.count <= EvaluateRequest.maximumCodeCharacters else {
            return .failure(
                CommandParser.invalid(
                    "Your code is \(code.count) characters, over the \(EvaluateRequest.maximumCodeCharacters) that "
                        + "`computer js` takes, so nothing ran. Split it into several calls; your variables carry over."
                ))
        }
        return .success(.evaluate(code, pdf: pdf, pdfOutput: pdfOutput))
    }
}
