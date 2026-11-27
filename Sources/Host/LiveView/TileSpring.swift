// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import CoreGraphics

/// A tile's position as a spring toward where it should rest, so a stack let go glides into its
/// corner and the tiles behind the dragged one trail it a little.
struct TileSpring: Equatable {
    var position: CGPoint
    var velocity = CGVector.zero

    /// How a tile moves: stiffness and damping per unit mass.
    struct Feel: Equatable {
        let stiffness: Double
        let damping: Double

        /// A response of about a third of a second with no overshoot to speak of: the snap into a
        /// corner and a tile taking its new place in the stack.
        static let settle = Feel(stiffness: 320, damping: 34)

        /// A tile behind the dragged one: softer, so the stack reads as one object being carried.
        static func trailing(depth: Int) -> Feel {
            Feel(stiffness: 220 / (1 + 0.25 * Double(depth)), damping: 28 / (1 + 0.1 * Double(depth)))
        }
    }

    /// Within half a point and two points a second of the target the tile counts as resting.
    static let restDistance = 0.5
    static let restSpeed = 2.0

    /// The integrator's step. Display frames are split into steps no longer than this, so a slow
    /// frame never makes a stiff spring overshoot.
    static let maxStep = 1.0 / 240

    /// Moves the tile `seconds` toward `target`.
    mutating func advance(toward target: CGPoint, feel: Feel, seconds: Double) {
        var left = min(seconds, 0.1)
        while left > 0 {
            let dt = min(left, Self.maxStep)
            let ax = feel.stiffness * (target.x - position.x) - feel.damping * velocity.dx
            let ay = feel.stiffness * (target.y - position.y) - feel.damping * velocity.dy
            velocity.dx += ax * dt
            velocity.dy += ay * dt
            position.x += velocity.dx * dt
            position.y += velocity.dy * dt
            left -= dt
        }
    }

    func rests(at target: CGPoint) -> Bool {
        hypot(target.x - position.x, target.y - position.y) <= Self.restDistance
            && hypot(velocity.dx, velocity.dy) <= Self.restSpeed
    }
}
