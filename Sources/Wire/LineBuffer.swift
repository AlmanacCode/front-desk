// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// Splits a byte stream into newline-terminated lines. Both ends of every connection read with it:
/// the CLI and the host on the socket, the host on the engine's pipe.
public struct LineBuffer: Sendable {
    private var pending = Data()
    private let maximumLineBytes: Int

    public init(maximumLineBytes: Int = WireCoding.maximumLineBytes) {
        self.maximumLineBytes = maximumLineBytes
    }

    /// Adds bytes and returns every line they complete, without the newline.
    public mutating func append(_ bytes: Data) throws(LineTooLong) -> [Data] {
        pending.append(bytes)
        var lines: [Data] = []
        let limit = LineTooLong(limit: maximumLineBytes)
        var start = pending.startIndex
        while let newline = pending[start...].firstIndex(of: WireCoding.newline) {
            guard newline - start <= maximumLineBytes else { throw limit }
            lines.append(Data(pending[start..<newline]))
            start = pending.index(after: newline)
        }
        guard pending.endIndex - start <= maximumLineBytes else { throw limit }
        if start != pending.startIndex { pending = Data(pending[start...]) }
        return lines
    }

    public struct LineTooLong: Error, Sendable, Equatable {
        public let limit: Int
    }
}
