// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

/// Stdio only. The host owns the runner and safety checks, as it does for the shell command.
struct MCPServer {
    let evaluate: (String, Deadline, String?, String?) async -> Result<RunReply, Problem>
    let forget: (Deadline) async -> Result<ForgetReply, Problem>
    private var initialized = false

    init(
        evaluate: @escaping (String, Deadline, String?, String?) async -> Result<RunReply, Problem>,
        forget: @escaping (Deadline) async -> Result<ForgetReply, Problem>
    ) {
        self.evaluate = evaluate
        self.forget = forget
    }

    static func run(shell: AgentShell, session: SessionKey?) async -> Int32 {
        // Some clients export no thread ID to their MCP subprocesses. The stdio connection is
        // their session boundary. Stop still binds to the host-verified calling process.
        let privateSession = session == nil
        let session = session ?? SessionKey("mcp:\(UUID().uuidString.lowercased())")
        let script = Script(output: Output(json: false), shell: shell, session: session)
        var server = Self(evaluate: script.evaluateReply, forget: script.forgetReply)
        let status = await server.serve()
        // Only an anonymous stdio session loses its identity on disconnect. Named
        // sessions must preserve their variables across client restarts.
        if privateSession { await script.releaseIfConnected() }
        return status
    }

    private mutating func serve() async -> Int32 {
        var lines = LineBuffer()
        var bytes = [UInt8](repeating: 0, count: 16 * 1024)
        do {
            while true {
                let size = read(STDIN_FILENO, &bytes, bytes.count)
                if size < 0 && errno == EINTR { continue }
                if size == 0 { return 0 }
                if size < 0 { return 74 }
                for line in try lines.append(Data(bytes.prefix(size))) {
                    if let reply = await receive(line), !Self.send(reply) { return 74 }
                }
            }
        } catch {
            _ = Self.send(.error(id: nil, code: -32700, message: "MCP message exceeded the line limit."))
            return 65
        }
    }

    private static func send(_ reply: Reply) -> Bool {
        do {
            return Descriptor(STDOUT_FILENO).writeAll(try WireCoding.encodeLine(reply))
        } catch {
            return false
        }
    }

    mutating func receive(_ line: Data) async -> Reply? {
        let message: JSONValue
        do {
            message = try WireCoding.decode(JSONValue.self, from: line)
        } catch {
            return .error(id: nil, code: -32700, message: "Invalid JSON.")
        }
        let id = message["id"]
        guard message["jsonrpc"] == .string("2.0"), let method = message["method"]?.stringValue,
            id == nil || id?.numberValue != nil || id?.stringValue != nil
        else { return .error(id: nil, code: -32600, message: "Invalid MCP request.") }
        guard let id else { return nil }  // Notifications never receive a reply.
        let params = message["params"]
        switch method {
        case "initialize":
            guard let version = params?["protocolVersion"]?.stringValue else { return .invalidParams(id) }
            let versions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
            initialized = true
            return Reply(
                id: id,
                result: .object([
                    "protocolVersion": .string(versions.contains(version) ? version : versions[0]),
                    "serverInfo": .object(["name": .string("front_desk"), "version": .string(ProductVersion.current)]),
                    "capabilities": .object(["tools": .object([:])]),
                ]))
        case "ping":
            return Reply(id: id, result: .object([:]))
        default:
            guard initialized else { return .error(id: id, code: -32002, message: "Initialize MCP first.") }
            switch method {
            case "tools/list":
                return Reply(id: id, result: .object(["tools": .array(MCPTools.list)]))
            case "tools/call":
                return await call(id, params)
            default:
                return .error(id: id, code: -32601, message: "MCP method not found.")
            }
        }
    }

    private func call(_ id: JSONValue, _ params: JSONValue?) async -> Reply {
        let args: [String: JSONValue]
        switch params?["arguments"] {
        case nil: args = [:]
        case .object(let fields): args = fields
        default: return .invalidParams(id)
        }
        switch params?["name"]?.stringValue {
        case "js":
            guard let code = args["code"]?.stringValue,
                !code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                code.count <= EvaluateRequest.maximumCodeCharacters,
                args.keys.allSatisfy({ ["code", "title", "timeout_ms", "pdf", "pdfOutput"].contains($0) }),
                args["pdf"] == nil || args["pdf"]?.stringValue?.hasPrefix("/") == true,
                args["title"] == nil || args["title"]?.stringValue != nil
            else { return .invalidParams(id) }
            if args["pdfOutput"] != nil,
                args["pdf"] == nil || args["pdfOutput"]?.stringValue?.hasPrefix("/") != true
            {
                return .tool(
                    id,
                    problem: Problem(
                        .invalidCommand,
                        detail:
                            "No code ran. Pass pdf and pdfOutput as absolute path strings. Put ifMatch inside computer.pdf({pages:'all',export:true,ifMatch:hash}) in code."
                    ))
            }
            let milliseconds = args["timeout_ms"]?.numberValue ?? Double(Timing.mcpDefaultMilliseconds)
            guard args["timeout_ms"] == nil || args["timeout_ms"]?.numberValue != nil,
                milliseconds.rounded() == milliseconds, milliseconds >= 1,
                milliseconds <= Double(Timing.mcpMaximumMilliseconds)
            else { return .invalidParams(id) }
            let deadline = Deadline(fromNow: .milliseconds(Int(milliseconds)))
            switch await evaluate(code, deadline, args["pdf"]?.stringValue, args["pdfOutput"]?.stringValue) {
            case .success(let reply):
                return .tool(id, text: reply.output, images: reply.images?.map(\.jpeg) ?? [], problem: reply.problem)
            case .failure(let problem):
                return .tool(id, problem: problem)
            }
        case "js_reset":
            guard args.isEmpty else { return .invalidParams(id) }
            let deadline = Deadline(fromNow: .milliseconds(Timing.mcpDefaultMilliseconds))
            switch await forget(deadline) {
            case .success(let reply): return .tool(id, text: reply.output)
            case .failure(let problem): return .tool(id, problem: problem)
            }
        default:
            return .invalidParams(id)
        }
    }

    struct Reply: Encodable {
        let jsonrpc = "2.0"
        let id: JSONValue
        var result: JSONValue? = nil
        var error: Failure? = nil

        struct Failure: Encodable {
            let code: Int
            let message: String
        }

        static func error(id: JSONValue?, code: Int, message: String) -> Self {
            Self(id: id ?? .null, error: Failure(code: code, message: message))
        }

        static func invalidParams(_ id: JSONValue) -> Self {
            .error(id: id, code: -32602, message: "Invalid MCP tool or arguments. Check tools/list.")
        }

        static func tool(_ id: JSONValue, text: String = "", images: [String] = [], problem: Problem? = nil) -> Self {
            var content: [JSONValue] = []
            if !text.isEmpty { content.append(.object(["type": .string("text"), "text": .string(text)])) }
            for jpeg in images {
                content.append(
                    .object(["type": .string("image"), "mimeType": .string("image/jpeg"), "data": .string(jpeg)]))
            }
            if let problem {
                let detail = "[\(problem.type.rawValue)] \(problem.detail)" + Output.reasonSuffix(problem)
                content.append(.object(["type": .string("text"), "text": .string(detail)]))
            }
            return Self(id: id, result: .object(["content": .array(content), "isError": .bool(problem != nil)]))
        }
    }
}
