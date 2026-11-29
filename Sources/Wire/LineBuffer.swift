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
        var lines: [Data] = []
        let limit = LineTooLong(limit: maximumLineBytes)
        var start = bytes.startIndex
        // Only the new bytes can contain a delimiter. A large reply may span hundreds of reads.
        while let newline = bytes.range(of: Self.delimiter, in: start..<bytes.endIndex)?.lowerBound {
            guard newline - start <= maximumLineBytes - pending.count else { throw limit }
            pending.append(bytes[start..<newline])
            lines.append(pending)
            pending = Data()
            start = bytes.index(after: newline)
        }
        guard bytes.endIndex - start <= maximumLineBytes - pending.count else { throw limit }
        pending.append(bytes[start...])
        return lines
    }

    private static let delimiter = Data([WireCoding.newline])

    public struct LineTooLong: Error, Sendable, Equatable {
        public let limit: Int
    }
}
