// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Carbon
import Core
import Foundation
import Wire

/// The app's two shortcuts, from any app, through the Carbon hot-key API: it needs no permission
/// and does not depend on the activity tap, so both work while the tap is blind (secure input, a
/// switch turned off). Each needs two modifiers, so neither fires by accident.
///
/// - ⌃⌘⎋ stops every agent. Plain Escape stays ordinary input to the user's app.
/// - ⌃⌘C opens Front Desk's menu: the one way in that never needs the menu bar icon, which a
///   full menu bar hides behind the notch.
@MainActor
final class HotKeys {
    enum Key: UInt32, CaseIterable {
        case stop = 1
        case menu = 2

        var keyCode: Int {
            switch self {
            case .stop: kVK_Escape
            case .menu: kVK_ANSI_C
            }
        }

        var name: String {
            switch self {
            case .stop: "⌃⌘⎋"
            case .menu: "⌃⌘C"
            }
        }
    }

    private(set) var states: [Key: StopShortcutState] = [:]
    /// Kept alive here; the C handler holds an unretained pointer to it.
    private let presses: Presses
    private var handler: EventHandlerRef?
    private var hotKeys: [EventHotKeyRef] = []

    /// Posted on the main thread when ⌃⌘C is pressed; the menu, made later, listens for it.
    nonisolated static let menuPressed = Notification.Name("ComputerUseMenuShortcut")

    /// `stop` runs on the main thread, straight from the Carbon event.
    init(stop: @escaping @Sendable () -> Void) {
        let menu: @Sendable () -> Void = { NotificationCenter.default.post(name: Self.menuPressed, object: nil) }
        presses = Presses(actions: [Key.stop.rawValue: stop, Key.menu.rawValue: menu])
        var pressed = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let installed = InstallEventHandler(
            GetApplicationEventTarget(), hotKeyHandler, 1, &pressed, Unmanaged.passUnretained(presses).toOpaque(),
            &handler)
        for key in Key.allCases {
            // The signature is any four characters unique to this app; "CUSP", from before the rename.
            let id = EventHotKeyID(signature: 0x4355_5350, id: key.rawValue)
            var hotKey: EventHotKeyRef?
            let registered = RegisterEventHotKey(
                UInt32(key.keyCode), UInt32(controlKey | cmdKey), id, GetApplicationEventTarget(), 0, &hotKey)
            if installed == noErr, registered == noErr, let hotKey {
                hotKeys.append(hotKey)
                states[key] = .ready
            } else {
                states[key] = .taken
                Log.ui.error(
                    "Could not register \(key.name, privacy: .public): handler \(installed, privacy: .public), hot key \(registered, privacy: .public)"
                )
            }
        }
    }

    func state(_ key: Key) -> StopShortcutState { states[key] ?? .taken }

    fileprivate final class Presses: Sendable {
        let actions: [UInt32: @Sendable () -> Void]

        init(actions: [UInt32: @Sendable () -> Void]) {
            self.actions = actions
        }
    }
}

/// A C function, so it captures nothing: it reads which shortcut was pressed from the event.
private let hotKeyHandler: EventHandlerUPP = { _, event, userData in
    guard let userData, let event else { return OSStatus(eventNotHandledErr) }
    var id = EventHotKeyID()
    let read = GetEventParameter(
        event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
        MemoryLayout<EventHotKeyID>.size, nil, &id)
    guard read == noErr,
        let action = Unmanaged<HotKeys.Presses>.fromOpaque(userData).takeUnretainedValue().actions[id.id]
    else { return OSStatus(eventNotHandledErr) }
    action()
    return noErr
}
