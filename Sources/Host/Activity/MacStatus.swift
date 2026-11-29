// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Carbon
import Core
import CoreGraphics
import Darwin
import IOKit
import Wire

/// Reads whether the screen is available and whether secure input is on. Read fresh for every
/// check: both change at any moment and no notification covers every case.
enum MacStatus {
    static func current() -> MacState {
        let session = CGSessionCopyCurrentDictionary() as NSDictionary?
        return MacState(
            screen: screen(session), secureInput: secureInput(session), modifiersHeld: modifiersHeld() || buttonHeld())
    }

    /// A modifier counts as held when the keyboard's state says so and one of its keys is down: a
    /// flag left in the state by a key that is up is no key of the person's. Fn is left out: apps
    /// hardly read it, and dictation tools are held on it for as long as the person speaks.
    private static func modifiersHeld() -> Bool {
        let flags: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand]
        guard !CGEventSource.flagsState(.combinedSessionState).isDisjoint(with: flags) else { return false }
        // Left and right Shift, Control, Option and Command.
        let keys: [CGKeyCode] = [56, 60, 59, 62, 58, 61, 55, 54]
        return keys.contains { CGEventSource.keyState(.combinedSessionState, key: $0) }
    }

    /// Front Desk's own clicks go to one app and never into this state, so a button down here is
    /// the person's.
    private static func buttonHeld() -> Bool {
        [CGMouseButton.left, .right, .center].contains { CGEventSource.buttonState(.combinedSessionState, button: $0) }
    }

    /// The keys are the ones macOS publishes in the session dictionary. `kCGSSessionOnConsoleKey`
    /// is documented; no public API says whether the screen is locked, and
    /// `CGSSessionScreenIsLocked` is the entry macOS adds to the same dictionary while it is.
    private static func screen(_ session: NSDictionary?) -> ScreenState {
        guard let session else { return .otherUser }
        if (session["kCGSSessionOnConsoleKey"] as? Bool) == false { return .otherUser }
        return (session["CGSSessionScreenIsLocked"] as? Bool) == true ? .locked : .unlocked
    }

    /// Carbon reports whether keys are protected. The console entry and WindowServer can name
    /// different processes for the same login session. Use the console's recorded holder.
    private static func secureInput(_ session: NSDictionary?) -> MacState.SecureInput {
        guard IsSecureEventInputEnabled() else { return .off }
        guard let pid = consoleHolder(session) ?? holder(in: session) else { return .on(holder: nil) }
        return .on(holder: NSRunningApplication(processIdentifier: pid)?.localizedName ?? processName(pid))
    }

    private static func consoleHolder(_ session: NSDictionary?) -> pid_t? {
        guard let id = session?["CGSSessionUniqueSessionUUID"] as? String else { return nil }
        let root = IORegistryGetRootEntry(kIOMainPortDefault)
        guard root != IO_OBJECT_NULL else { return nil }
        defer { IOObjectRelease(root) }
        let users = IORegistryEntryCreateCFProperty(root, "IOConsoleUsers" as CFString, kCFAllocatorDefault, 0)
        let sessions = users?.takeRetainedValue() as? [NSDictionary]
        let console = sessions?.first {
            $0["CGSSessionUniqueSessionUUID"] as? String == id && $0["kCGSSessionOnConsoleKey"] as? Bool == true
        }
        return holder(in: console)
    }

    private static func holder(in session: NSDictionary?) -> pid_t? {
        guard let pid = (session?["kCGSSessionSecureInputPID"] as? NSNumber)?.int32Value, pid > 0 else { return nil }
        return pid
    }

    private static func processName(_ pid: pid_t) -> String? {
        // MAXCOMLEN is 16; proc_name fills at most twice that.
        var buffer = [CChar](repeating: 0, count: 64)
        guard proc_name(pid, &buffer, UInt32(buffer.count)) > 0 else { return nil }
        return String(decoding: buffer.prefix { $0 != 0 }.map(UInt8.init), as: UTF8.self)
    }
}
