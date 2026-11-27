// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// Arguments the CLI passes when it opens the app, so the host knows why it started.
public enum LaunchArgument {
    /// An agent's command started the app: setup shows without taking the keyboard.
    public static let forAgent = "--for-agent"
}
