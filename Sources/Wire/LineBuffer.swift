// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// Splits a byte stream into delimited lines. Both ends of every connection read with it:
/// the CLI and the host on the socket, the host on the engine's pipe.
public struct LineBuffer: Sendable {
    private var pending = Data()
    private let maximumLineBytes: Int
    private let delimiter: UInt8

    public init(maximumLineBytes: Int = WireCoding.maximumLineBytes, delimiter: UInt8 = WireCoding.newline) {
        self.maximumLineBytes = maximumLineBytes
        self.delimiter = delimiter
    }

    /// Adds bytes and returns every line they complete, without their delimiter.
    public mutating func append(_ bytes: Data) throws(LineTooLong) -> [Data] {
        pending.append(bytes)
        var lines: [Data] = []
        let limit = LineTooLong(limit: maximumLineBytes)
        var start = pending.startIndex
        while let end = pending[start...].firstIndex(of: delimiter) {
            guard end - start <= maximumLineBytes else { throw limit }
            lines.append(Data(pending[start..<end]))
            start = pending.index(after: end)
        }
        guard pending.endIndex - start <= maximumLineBytes else { throw limit }
        if start != pending.startIndex { pending = Data(pending[start...]) }
        return lines
    }

    public struct LineTooLong: Error, Sendable, Equatable {
        public let limit: Int
    }
}
