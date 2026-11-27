// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The version of this source tree. The CLI and the host both compile it, so `hello` can tell a
/// host that survived an update from the CLI beside it.
public enum ProductVersion {
    public static let current = "0.1.1"
}
