// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// One reply, in a JSON-RPC 2.0 envelope: a typed result, or an error whose `data` is the full
/// Problem. A reply carries no method, so the client decodes it as the type its request expects.
public struct ReplyEnvelope<Value: Sendable & Equatable & Codable>: Sendable, Equatable, Codable {
    /// Absent only when the host could not read the request's id.
    public let id: Int?
    public let outcome: Result<Value, Problem>

    public init(id: Int?, outcome: Result<Value, Problem>) {
        self.id = id
        self.outcome = outcome
    }

    private enum CodingKeys: String, CodingKey {
        case jsonrpc, id, result, error
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try JSONRPC.checkVersion(in: container, key: .jsonrpc)
        id = try container.decodeIfPresent(Int.self, forKey: .id)
        if container.contains(.error) {
            outcome = .failure(try container.decode(JSONRPC.ErrorObject.self, forKey: .error).data)
        } else {
            outcome = .success(try container.decode(Value.self, forKey: .result))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(JSONRPC.version, forKey: .jsonrpc)
        if let id {
            try container.encode(id, forKey: .id)
        } else {
            try container.encodeNil(forKey: .id)
        }
        switch outcome {
        case .success(let value): try container.encode(value, forKey: .result)
        case .failure(let problem): try container.encode(JSONRPC.ErrorObject(problem), forKey: .error)
        }
    }
}

/// The result type of a reply that can only be a failure: a request the host could not read, or
/// one sent before `hello`. It encodes exactly like any other failed reply.
public struct NoResult: Sendable, Equatable, Codable {}
