// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// The few MCP (JSON-RPC 2.0) shapes the adapter sends and reads. Tool results stay `JSONValue`
/// here and are mapped to Core types once, in `CuaDriverEngine`.
struct MCPRequest: Encodable {
    let jsonrpc = "2.0"
    /// Absent for a notification.
    let id: Int?
    let method: String
    let params: JSONValue?
}

struct MCPReply: Decodable {
    let id: Int?
    let result: JSONValue?
    let error: Failure?

    struct Failure: Decodable {
        let code: Int
        let message: String
    }
}

enum MCP {
    /// The MCP revision the adapter speaks; the child answers with the one it chose.
    static let protocolVersion = "2025-06-18"

    static func initialize(clientVersion: String) -> JSONValue {
        .object([
            "protocolVersion": .string(protocolVersion),
            "capabilities": .object([:]),
            "clientInfo": .object(["name": .string("computer-use-host"), "version": .string(clientVersion)]),
        ])
    }

    static func toolCall(_ name: String, arguments: [String: JSONValue] = [:]) -> JSONValue {
        .object(["name": .string(name), "arguments": .object(arguments)])
    }
}
