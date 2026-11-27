// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// How messages become bytes: one JSON object per line. Sorted keys make the bytes stable, so
/// golden transcripts compare exactly; a newline cannot occur inside an encoded object, because
/// JSON escapes it in strings.
public enum WireCoding {
    public static func encodeLine(_ value: some Encodable) throws -> Data {
        var data = try encoder.encode(value)
        data.append(newline)
        return data
    }

    public static func decode<Value: Decodable>(_ type: Value.Type, from line: Data) throws -> Value {
        try JSONDecoder().decode(type, from: line)
    }

    public static let newline = UInt8(ascii: "\n")

    /// The largest line either side accepts. A doctor reply is a few kilobytes; later, state text is
    /// capped near 5,000 tokens and anything larger is a file path, so 4 MiB only stops a runaway peer.
    public static let maximumLineBytes = 4 * 1024 * 1024

    private static var encoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}
