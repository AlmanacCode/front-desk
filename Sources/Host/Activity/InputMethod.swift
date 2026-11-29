// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Carbon
import os

/// The input method the person types through, if any: Japanese, Chinese, Korean and the like turn
/// key presses into their own text (romaji into kana, a composition the person confirms), and they
/// do the same to an agent's keys in an app behind. A plain keyboard layout (US, Dvorak,
/// Devanagari) never does.
///
/// macOS answers input-source questions only on the main thread (it stops a process that asks from
/// another while it rebuilds its list), and a call reads this from anywhere, so the answer is kept
/// here and read again on the main thread whenever macOS says the selected source changed.
enum InputMethod {
    private static let current = OSAllocatedUnfairLock<String?>(initialState: nil)

    /// The input method's name, or nil for a keyboard layout.
    static var active: String? { current.withLock { $0 } }

    /// Reads it now and again on every change, for the host's lifetime.
    @MainActor
    static func watch() -> any NSObjectProtocol {
        refresh()
        return DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String), object: nil,
            queue: .main
        ) { _ in
            MainActor.assumeIsolated { refresh() }
        }
    }

    @MainActor
    private static func refresh() {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        let method =
            composes(type: string(source, kTISPropertyInputSourceType))
            ? string(source, kTISPropertyLocalizedName) ?? "an input method" : nil
        current.withLock { $0 = method }
    }

    /// Input modes and input methods compose; layouts, and the palettes beside them, do not.
    static func composes(type: String?) -> Bool {
        guard let type else { return false }
        return [
            kTISTypeKeyboardInputMode, kTISTypeKeyboardInputMethodModeEnabled, kTISTypeKeyboardInputMethodWithoutModes,
        ]
        .map { $0 as String }.contains(type)
    }

    private static func string(_ source: TISInputSource, _ key: CFString) -> String? {
        guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
        return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
    }
}
