// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Carbon
import Core
import CoreGraphics
import Darwin
import Wire

/// Reads whether the screen is available and whether secure input is on. Read fresh for every
/// check: both change at any moment and no notification covers every case.
enum MacStatus {
    static func current() -> MacState {
        let session = CGSessionCopyCurrentDictionary() as NSDictionary?
        return MacState(screen: screen(session), secureInput: secureInput(session))
    }

    /// The keys are the ones macOS publishes in the session dictionary. `kCGSSessionOnConsoleKey`
    /// is documented; no public API says whether the screen is locked, and
    /// `CGSSessionScreenIsLocked` is the entry macOS adds to the same dictionary while it is.
    private static func screen(_ session: NSDictionary?) -> ScreenState {
        guard let session else { return .otherUser }
        if (session["kCGSSessionOnConsoleKey"] as? Bool) == false { return .otherUser }
        return (session["CGSSessionScreenIsLocked"] as? Bool) == true ? .locked : .unlocked
    }

    /// `IsSecureEventInputEnabled` is the public answer to whether secure input is on. Only the
    /// session dictionary names which process turned it on.
    private static func secureInput(_ session: NSDictionary?) -> MacState.SecureInput {
        guard IsSecureEventInputEnabled() else { return .off }
        guard let pid = (session?["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value, pid > 0 else {
            return .on(holder: nil)
        }
        return .on(holder: NSRunningApplication(processIdentifier: pid)?.localizedName ?? processName(pid))
    }

    private static func processName(_ pid: pid_t) -> String? {
        // MAXCOMLEN is 16; proc_name fills at most twice that.
        var buffer = [CChar](repeating: 0, count: 64)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
    }
}
