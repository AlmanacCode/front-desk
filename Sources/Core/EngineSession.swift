// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Foundation

/// One stretch of an agent's work as the engine knows it: from its first read until its last app is
/// released. The engine refuses an ended session, and a name is worn again by the same agent's next
/// work and, a day later, by another conversation's. So `id` alone says which session this is, and
/// `nameTag` is only what its cursor shows.
public struct EngineSession: Sendable, Hashable, Identifiable {
    public let id: UUID
    public let nameTag: String

    public init(id: UUID = UUID(), nameTag: String) {
        self.id = id
        self.nameTag = nameTag
    }
}
