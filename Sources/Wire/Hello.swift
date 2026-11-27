// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The first request on every connection. The host answers with its own protocol and version, or
/// with `version_mismatch` when the protocols differ.
public struct Hello: Sendable, Equatable, Codable {
    public let `protocol`: Int
    public let client: Software
    public let bundlePath: String?

    public init(protocol: Int = ProtocolVersion.current, client: Software, bundlePath: String? = nil) {
        self.protocol = `protocol`
        self.client = client
        self.bundlePath = bundlePath
    }
}

public struct HelloReply: Sendable, Equatable, Codable {
    public let `protocol`: Int
    public let host: Software

    public init(protocol: Int = ProtocolVersion.current, host: Software) {
        self.protocol = `protocol`
        self.host = host
    }
}

/// A named, versioned program on either end of the socket.
public struct Software: Sendable, Equatable, Codable {
    public let name: String
    public let version: String

    public init(name: String, version: String) {
        self.name = name
        self.version = version
    }
}
