// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// One request from a client, in a JSON-RPC 2.0 envelope.
public struct RequestEnvelope: Sendable, Equatable, Codable {
    public let id: Int
    public let request: Request

    public init(id: Int, request: Request) {
        self.id = id
        self.request = request
    }

    private enum CodingKeys: String, CodingKey {
        case jsonrpc, id, method, params
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        try JSONRPC.checkVersion(in: container, key: .jsonrpc)
        id = try container.decode(Int.self, forKey: .id)
        let method = try container.decode(Request.Method.self, forKey: .method)
        switch method {
        case .hello: request = .hello(try container.decode(Hello.self, forKey: .params))
        case .doctor: request = .doctor(try container.decode(DoctorRequest.self, forKey: .params))
        case .end: request = .end(try container.decode(EndRequest.self, forKey: .params))
        case .run: request = .run(try container.decode(RunRequest.self, forKey: .params))
        case .evaluate: request = .evaluate(try container.decode(EvaluateRequest.self, forKey: .params))
        case .forget: request = .forget(try container.decode(ForgetRequest.self, forKey: .params))
        case .setup: request = .setup(try container.decode(SetupRequest.self, forKey: .params))
        case .browser: request = .browser(try container.decode(BrowserRequest.self, forKey: .params))
        }
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(JSONRPC.version, forKey: .jsonrpc)
        try container.encode(id, forKey: .id)
        try container.encode(request.method, forKey: .method)
        switch request {
        case .hello(let params): try container.encode(params, forKey: .params)
        case .doctor(let params): try container.encode(params, forKey: .params)
        case .end(let params): try container.encode(params, forKey: .params)
        case .run(let params): try container.encode(params, forKey: .params)
        case .evaluate(let params): try container.encode(params, forKey: .params)
        case .forget(let params): try container.encode(params, forKey: .params)
        case .setup(let params): try container.encode(params, forKey: .params)
        case .browser(let params): try container.encode(params, forKey: .params)
        }
    }
}
