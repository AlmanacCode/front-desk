// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// An absolute point in time after which the client no longer waits. The CLI computes it from the
/// agent's shell; the host does not start work, or keep waiting, past it. Whole milliseconds since
/// 1970, so it survives a JSON round trip exactly.
public struct Deadline: Sendable, Equatable, Comparable, Codable {
    public let millisecondsSince1970: Int64

    public init(millisecondsSince1970: Int64) {
        self.millisecondsSince1970 = millisecondsSince1970
    }

    public init(_ date: Date) {
        millisecondsSince1970 = Int64((date.timeIntervalSince1970 * 1000).rounded(.down))
    }

    public init(fromNow duration: Duration) {
        self.init(Date().addingTimeInterval(duration.timeInterval))
    }

    public var date: Date {
        Date(timeIntervalSince1970: Double(millisecondsSince1970) / 1000)
    }

    /// The same deadline, `duration` sooner.
    public func earlier(by duration: Duration) -> Deadline {
        Deadline(millisecondsSince1970: millisecondsSince1970 - Int64(duration.timeInterval * 1000))
    }

    /// Time left from now; zero once the deadline has passed.
    public var remaining: Duration {
        .milliseconds(max(0, millisecondsSince1970 - Deadline(Date()).millisecondsSince1970))
    }

    public static func < (lhs: Deadline, rhs: Deadline) -> Bool {
        lhs.millisecondsSince1970 < rhs.millisecondsSince1970
    }

    public init(from decoder: any Decoder) throws {
        millisecondsSince1970 = try decoder.singleValueContainer().decode(Int64.self)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(millisecondsSince1970)
    }
}

extension Duration {
    /// Seconds as a `TimeInterval`, for Foundation and POSIX APIs that take one.
    public var timeInterval: TimeInterval {
        let (seconds, attoseconds) = components
        return Double(seconds) + Double(attoseconds) / 1e18
    }
}
