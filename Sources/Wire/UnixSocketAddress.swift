// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Darwin
public import Foundation

/// A `sockaddr_un` for a path, built once so `bind` (host) and `connect` (CLI) agree byte for byte.
public struct UnixSocketAddress: Sendable {
    private let storage: sockaddr_un

    /// Fails when the path does not fit `sun_path`, instead of truncating it.
    public init?(_ url: URL) {
        let path = Array(url.path(percentEncoded: false).utf8)
        var address = sockaddr_un()
        guard path.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        withUnsafeMutableBytes(of: &address.sun_path) { buffer in
            buffer.copyBytes(from: path)
        }
        storage = address
    }

    /// Calls `body` with the address as the generic `sockaddr` that `bind` and `connect` take.
    public func withSockaddr<Result>(_ body: (UnsafePointer<sockaddr>, socklen_t) -> Result) -> Result {
        withUnsafePointer(to: storage) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { address in
                body(address, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
    }
}
