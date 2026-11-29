// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import Wire

/// The menu bar item: a name tag in one of three states, and the menu under it, rebuilt from the
/// model each time it opens so it never shows a stale list.
@MainActor
final class StatusMenu: NSObject, NSMenuDelegate {
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let model: HostModel
    private let actions: Actions
    private var shownGlyph: HostModel.Glyph?

    struct Actions {
        let stop: @MainActor (SessionKey) -> Void
        let stopAll: @MainActor () -> Void
        /// Opens setup at the switches that are off.
        let fix: @MainActor () -> Void
        var resume: @MainActor () -> Void = {}
        var enableScreen: @MainActor () -> Void = {}
        var screenDisabled: @MainActor () -> Bool = { false }
        var unfinished: @MainActor () -> Bool = { false }
        let settings: @MainActor () -> Void
        let copyReport: @MainActor () -> Void
        let quit: @MainActor () -> Void
    }

    init(model: HostModel, actions: Actions) {
        self.model = model
        self.actions = actions
        super.init()
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        showGlyph()
    }

    /// The menu bar item's place on screen, for the cards that hang under it.
    var anchor: NSRect? { item.button?.window?.frame }

    /// Where the item is, when the user can see it; nil when a full menu bar hides it.
    var seenFrame: NSRect? {
        guard let window = item.button?.window else { return nil }
        let seen = MenuBarSight.isSeen(
            window.frame, visible: window.occlusionState.contains(.visible),
            screens: NSScreen.screens.map(MenuBarSight.Screen.init))
        return seen ? window.frame : nil
    }

    /// Whether the display with the menu bar has a notch, for the words that say why the item is hidden.
    var notched: Bool {
        NSScreen.screens.first.map { MenuBarSight.Screen($0).hasNotch } ?? false
    }

    /// ⌃⌘C: the menu from the item when it is in view, else under the pointer, so it opens even
    /// when the menu bar hides the item.
    func open() {
        if seenFrame != nil, let button = item.button {
            button.performClick(nil)
        } else {
            item.menu?.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
        }
    }

    /// Called after every model change.
    func showGlyph() {
        let glyph = model.glyph
        guard glyph != shownGlyph else { return }
        shownGlyph = glyph
        item.button?.image =
            switch glyph {
            case .idle: NameTagGlyph.image(.idle)
            case .working: NameTagGlyph.image(.working)
            case .needsYou: NameTagGlyph.image(.needsYou)
            }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let header = label(MenuText.header(working: model.working, switchesOff: model.switchesOff))
        if model.switchesOff.isEmpty, model.working.count == 1 {
            header.image = AgentIcons.menuPresenceImage(for: model.working[0].nameTag)
        }
        menu.addItem(header)
        if actions.unfinished() { menu.addItem(entry("Resume Setup…", #selector(resume))) }
        if model.switchesOff.contains(.accessibility) { menu.addItem(entry("Fix it", #selector(fix))) }
        if actions.screenDisabled() || model.switchesOff.contains(.screenRecording) {
            menu.addItem(entry("Turn On Screen Access…", #selector(enableScreen)))
        }
        if model.keyboardElsewhere { menu.addItem(label(MenuText.keyboardElsewhere)) }
        // With one agent the header already says what it is doing.
        for session in model.working {
            let row = entry(model.working.count > 1 ? MenuText.row(session) : "Stop", #selector(stop(_:)))
            row.representedObject = session.session.rawValue
            if model.working.count > 1 { row.image = AgentIcons.menuPresenceImage(for: session.nameTag) }
            if model.working.count > 1 { row.attributedTitle = Self.withStop(MenuText.row(session)) }
            menu.addItem(row)
        }
        let stopAll = entry("Stop all", #selector(stopAll))
        // Shown, not handled here: the shortcut works from any app through `HotKeys`.
        stopAll.keyEquivalent = "\u{1b}"
        stopAll.keyEquivalentModifierMask = [.control, .command]
        menu.addItem(stopAll)

        let now = Date()
        let recent = model.recent.prefix(while: { now.timeIntervalSince($0.latest) < Timing.recentlyKept.timeInterval })
        if !recent.isEmpty {
            menu.addItem(.separator())
            menu.addItem(label("Recently"))
            for row in recent.prefix(3) {
                let item = NSMenuItem(title: MenuText.recent(row, now: now), action: nil, keyEquivalent: "")
                item.indentationLevel = 1
                item.image = AgentIcons.menuPresenceImage(for: row.nameTag)
                let steps = NSMenu()
                for step in row.steps {
                    steps.addItem(label(MenuText.step(step, app: row.app)))
                }
                item.submenu = steps
                menu.addItem(item)
            }
        }

        menu.addItem(.separator())
        menu.addItem(entry("Settings…", #selector(settings), key: ","))
        menu.addItem(entry("Copy a report", #selector(copyReport)))
        menu.addItem(.separator())
        menu.addItem(entry("Quit Front Desk", #selector(quit), key: "q"))
    }

    private func entry(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: key)
        entry.target = self
        return entry
    }

    private func label(_ title: String, indented: Bool = false) -> NSMenuItem {
        let label = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        label.isEnabled = false
        label.indentationLevel = indented ? 1 : 0
        return label
    }

    /// "Claude 1 is using Mail" with "Stop" at the right edge; the whole row is the button.
    private static func withStop(_ title: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        // 320 pt: wider than any row's text, so "Stop" lines up at the right edge.
        paragraph.tabStops = [NSTextTab(textAlignment: .right, location: 320)]
        return NSAttributedString(
            string: "\(title)\tStop", attributes: [.paragraphStyle: paragraph, .font: NSFont.menuFont(ofSize: 0)])
    }

    @objc private func stop(_ sender: NSMenuItem) {
        guard let key = sender.representedObject as? String else { return }
        actions.stop(SessionKey(key))
    }

    @objc private func settings() { actions.settings() }
    @objc private func stopAll() { actions.stopAll() }
    @objc private func resume() { actions.resume() }
    @objc private func enableScreen() { actions.enableScreen() }
    @objc private func fix() { actions.fix() }
    @objc private func copyReport() { actions.copyReport() }
    @objc private func quit() { actions.quit() }
}
