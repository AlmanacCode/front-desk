// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// How this `computer` was compiled.
enum Build {
    /// Only debug builds, which tests run, let `COMPUTER_SESSION` choose the session. In a release
    /// build an agent could otherwise pick a fresh session by setting a variable.
    #if DEBUG
        static let isDebug = true
    #else
        static let isDebug = false
    #endif
}
