// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import ApplicationServices
import CoreGraphics
import Wire

/// The two macOS switches the host needs. Read fresh every time, never cached: the user can turn
/// either off at any moment in System Settings.
enum Permissions {
    static func status() -> [PermissionStatus] {
        [
            PermissionStatus(permission: .accessibility, granted: AXIsProcessTrusted()),
            PermissionStatus(permission: .screenRecording, granted: CGPreflightScreenCaptureAccess()),
        ]
    }
}
