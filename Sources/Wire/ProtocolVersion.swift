// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The version of the CLI↔host protocol. An integer, bumped only on a breaking change; the first
/// request on every connection is `hello`, which compares it.
public enum ProtocolVersion {
    public static let current = 1
}
