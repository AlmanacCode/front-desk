// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import ApplicationServices
import Core

/// Preview resolves its application menu against the main document. Reading
/// another window does not select it. Never raise a window or activate the app.
enum PreviewMenu {
    static func bind(_ target: Window) -> Bool {
        let read = AppReader.Read()
        let app = AppReader.application(target.pid)
        func windowID(_ attribute: String) -> Int? {
            guard let window: AXUIElement = read.attribute(app, attribute) else { return nil }
            return read.id(window)
        }
        guard let main = windowID(kAXMainWindowAttribute), windowID(kAXFocusedWindowAttribute) == main
        else { return false }
        if main == target.number { return true }

        guard let front = KeyboardReading.frontProcess(), front != target.pid else { return false }
        func ownerUnchanged() -> Bool {
            KeyboardReading.frontProcess() == front && KeyboardReading.keyFocusProcess() == front
        }
        guard ownerUnchanged(), WindowList.pointsMiss(target) == nil,
            let windows: [AXUIElement] = read.attribute(app, kAXWindowsAttribute),
            let document = windows.first(where: { read.id($0) == target.number }),
            (read.attribute(document, kAXSubroleAttribute) as String?) == kAXStandardWindowSubrole,
            (read.attribute(document, kAXMinimizedAttribute) as Bool?) == false,
            let children: [AXUIElement] = read.attribute(document, kAXChildrenAttribute),
            !children.contains(where: { (read.attribute($0, kAXRoleAttribute) as String?) == kAXSheetRole }),
            windowID(kAXMainWindowAttribute) == main, windowID(kAXFocusedWindowAttribute) == main,
            ownerUnchanged(), read.limit(document),
            AXUIElementSetAttributeValue(document, kAXMainAttribute as CFString, kCFBooleanTrue) == .success
        else { return false }
        return windowID(kAXMainWindowAttribute) == target.number
            && windowID(kAXFocusedWindowAttribute) == target.number && ownerUnchanged()
    }
}
