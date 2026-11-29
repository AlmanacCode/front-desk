// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// An engine with one app, Contacts, showing a new-contact form: two settable fields found by their
/// placeholders, a note that only takes typing, and Done, which saves the contact and replaces the
/// form with one line. Inputs are recorded.
actor FormEngine: Engine {
    let contacts = App(
        pid: 9, name: "Contacts", bundleID: "com.apple.AddressBook", path: "/System/Applications/Contacts.app")
    let window = Window(pid: 9, number: 90, title: "New Contact", frame: Rect(x: 0, y: 0, width: 600, height: 400))
    var values: [String: String] = ["first": "", "last": "", "note": ""]
    var saved = false
    let jpeg: Data?

    private let confirmSaveByReading: Bool
    private(set) var reads = 0

    init(jpeg: Data? = nil, confirmSaveByReading: Bool = false) {
        self.jpeg = jpeg
        self.confirmSaveByReading = confirmSaveByReading
    }

    /// The person typed into a field: its value changed with no input from an agent.
    func personTyped(_ text: String, in field: String) { values[field] = text }
    var inputs: [EngineInput] = []

    func health(deadline: Deadline) async throws(EngineError) -> EngineHealth {
        EngineHealth(version: "test", commit: nil, attributedToHost: true)
    }

    func apps(deadline: Deadline) async throws(EngineError) -> [App] {
        [contacts, App(pid: App.notRunning, name: "Notes", bundleID: "com.apple.Notes")]
    }

    func windows(of pid: Int32, deadline: Deadline) async throws(EngineError) -> [WindowListing] {
        [WindowListing(window: window, zIndex: 1, onScreen: true)]
    }

    func launch(_ app: App, deadline: Deadline) async throws(EngineError) -> App { contacts }

    func read(_ window: Window, nameTag: String, deadline: Deadline) async throws(EngineError) -> WindowRead {
        reads += 1
        let children: [Element]
        if saved {
            children = [
                Element(
                    role: "AXStaticText", identity: ElementIdentity("saved"), roleDescription: "text",
                    value: "Saved \(values["first"] ?? "") \(values["last"] ?? "")")
            ]
        } else {
            children = [
                field("first", placeholder: "First"), field("last", placeholder: "Last"),
                Element(
                    role: "AXTextArea", identity: ElementIdentity("note"), locator: ElementLocator("note"),
                    roleDescription: "text entry area", description: "Note", value: values["note"], settable: false),
                Element(
                    role: "AXButton", identity: ElementIdentity("done"), locator: ElementLocator("done"),
                    roleDescription: "button", title: "Done"),
            ]
        }
        let root = Element(
            role: "AXWindow", identity: ElementIdentity("window"), locator: ElementLocator("window"),
            roleDescription: "standard window", title: "New Contact", children: children)
        return WindowRead(window: self.window, appName: "Contacts", roots: [root], lineage: "one")
    }

    private func field(_ key: String, placeholder: String) -> Element {
        Element(
            role: "AXTextField", identity: ElementIdentity(key), locator: ElementLocator(key),
            roleDescription: "text field", value: values[key], placeholder: placeholder, settable: true)
    }

    func screenshot(
        _ window: Window, nameTag: String, file: URL, longestSide: Int, deadline: Deadline
    ) async throws(EngineError) -> ScreenshotFile {
        guard let jpeg else { return ScreenshotFile(path: "/shots/contacts.jpg", width: 600, height: 400) }
        do {
            try jpeg.write(to: file)
        } catch {
            throw .refused(.other(code: "write_failed"))
        }
        return ScreenshotFile(path: file.path, width: 600, height: 400)
    }

    func perform(
        _ input: EngineInput, to destination: Destination, nameTag: String, deadline: Deadline,
        connected: @escaping @Sendable () -> Bool
    ) async throws(EngineError) {
        inputs.append(input)
        switch input {
        case .setValue(let locator, let text):
            guard !saved else { throw .refused(.elementGone) }
            values[locator.rawValue] = text
        case .type(let text):
            values["note", default: ""] += text
        case .clickElement(let locator, _) where locator.rawValue == "done":
            guard !saved else { throw .refused(.elementGone) }
            saved = true
            if confirmSaveByReading { throw .effectUnverified }
        default:
            break
        }
    }

    func giveKeyboardBack(to pid: Int32, window: Int?, deadline: Deadline) async throws(EngineError) {}

    func cancelInFlight() async -> Bool { false }

    func startCursor(nameTag: String, deadline: Deadline) async throws(EngineError) {}

    func endCursor(nameTag: String) async {}

    func shutdown() async {}
}
