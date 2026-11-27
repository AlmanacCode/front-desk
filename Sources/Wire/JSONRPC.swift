// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The JSON-RPC 2.0 details both envelopes share.
enum JSONRPC {
    static let version = "2.0"

    /// Every Problem travels under one JSON-RPC code; clients switch on `data.type`.
    static let problemCode = -32000

    struct ErrorObject: Codable {
        let code: Int
        let message: String
        let data: Problem

        init(_ problem: Problem) {
            code = problemCode
            message = problem.detail
            data = problem
        }
    }

    static func checkVersion<Key: CodingKey>(in container: KeyedDecodingContainer<Key>, key: Key) throws {
        let found = try container.decode(String.self, forKey: key)
        guard found == version else {
            throw DecodingError.dataCorruptedError(
                forKey: key, in: container, debugDescription: "jsonrpc must be \"\(version)\"")
        }
    }
}
