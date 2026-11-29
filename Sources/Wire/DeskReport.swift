// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// What the agent desk's display holder writes to the host, one JSON object per line on its
/// standard output. The holder is the host's child and lives exactly as long as its display: macOS
/// keeps a display whose origin was moved until the process that made it exits. The host ends it
/// by closing the holder's standard input, and so does a host that crashes.
public enum DeskReport: Sendable, Equatable, Codable {
    /// The display is up and parked where it meets the person's displays at one corner at most.
    /// Frame in global points, top-left origin; `scale` is its backing scale.
    case ready(display: UInt32, frame: DeskFrame, scale: Double, milliseconds: Int)
    /// The holder is letting its display go, and why. The display is gone once the process exits.
    case releasing(reason: DeskRelease)
}

public struct DeskFrame: Sendable, Equatable, Codable {
    public let x: Double
    public let y: Double
    public let width: Double
    public let height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
    }
}

public enum DeskRelease: String, Sendable, Equatable, Codable {
    /// This macOS lacks the virtual display classes.
    case unavailable
    /// macOS did not make the display, or never listed it as active.
    case notCreated
    /// A display of the person's moved, mirrored, became main, came or went.
    case personDisplaysChanged
    /// The display could not be parked at a corner of the person's displays, or macOS moved it.
    case notParked
    /// The host closed the holder's input: it let the desk go, quit or crashed.
    case asked
}
