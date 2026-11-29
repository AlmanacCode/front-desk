// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors
//
// Stand-ins and probes for the acceptance runs: what each app receives, exactly, and what the
// person's pointer, modifiers, menu bar, cursor and clipboard do meanwhile. Compiled together with
// Helpers.swift (which is copied to main.swift by the scripts), never into the product.
//
//   Echo Pad.app              the agent's app, behind: two windows, a text view, a button, a pointer
//                             surface and a tall scroll view; logs every event it receives to
//                             $LOG/echo.log
//   helpers sample FILE       until killed, appends every change of the pointer location, the HID
//                             and session modifier state, the menu bar's owner, the front app, the
//                             cursor's image and the clipboard: "<ms> <what> <value>"
//   helpers hid-flags MODS SECONDS
//                             holds modifiers (shift,cmd,option,ctrl,fn,caps) as the person, then
//                             lets go; caps toggles Caps Lock on and back off
//   helpers hid-click X Y [COUNT]
//   helpers hid-drag X1 Y1 X2 Y2 STEPS HOLD-MS
//   helpers hid-scroll X Y LINES COUNT
//   helpers hid-rclick X Y    the person's right click, which opens a context menu (left open)
//                             the person's pointer, in screen points from the top left; only when a
//                             stand-in's window is topmost at every point, and the pointer is put back
//   helpers hid-keys CODES    presses virtual key codes (comma-separated) as a keyboard does: the
//                             current input source turns them into text
//   helpers frame PID TITLE   prints "x y w h" of that app's window, screen points from the top left
//   helpers input-source [ID] prints the current input source; with an ID, enables and selects it
//   helpers clip-guard CMD... runs CMD with the person's clipboard kept in memory and put back
//                             exactly; prints "changed=0|1 restored=0|1"
//   helpers caps [on|off]      prints Caps Lock's state; with on or off, sets it as its key does
//   helpers input-source-off ID
//                             turns that input source off again (it leaves the list of sources)

import AppKit
import Carbon
import IOKit.hid

/// Every event an app receives, before AppKit dispatches it. One line per event: enough to say who
/// sent it (`src` is the posting process, `mk` whether it carries an agent's marker), what it was,
/// with which modifiers on the event (`mods`) and in the app's view of the keyboard (`now`), and
/// where it landed.
final class EchoLog {
    let file: String
    private var monitor: Any?

    init(file: String) {
        self.file = file
    }

    func start() {
        monitor = NSEvent.addLocalMonitorForEvents(matching: .any) { [file] event in
            append(file, Self.line(event))
            return event
        }
        let center = NotificationCenter.default
        center.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { [file] note in
            append(file, "keywin \(now()) \((note.object as? NSWindow)?.title ?? "-")")
        }
        center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { [file] _ in
            append(file, "active \(now()) 1")
        }
        center.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [file] _ in
            append(file, "active \(now()) 0")
        }
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [file] _ in
            append(file, "menu \(now()) begin")
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [file] _ in
            append(file, "menu \(now()) end")
        }
    }

    static func line(_ event: NSEvent) -> String {
        let cg = event.cgEvent
        let source = cg?.getIntegerValueField(.eventSourceUnixProcessID) ?? -1
        let marked = (cg?.getIntegerValueField(.eventSourceUserData) ?? 0) != 0
        var parts = [
            "ev", "\(now())", "\(event.type.rawValue)", "win=\(event.window?.title.replacingOccurrences(of: " ", with: "_") ?? "-")",
            "mods=\(hex(event.modifierFlags.rawValue))", "now=\(hex(NSEvent.modifierFlags.rawValue))", "src=\(source)",
            "mk=\(marked ? 1 : 0)",
        ]
        switch event.type {
        case .keyDown, .keyUp:
            parts += [
                "kc=\(event.keyCode)", "ch=\(escape(event.characters ?? ""))",
                "raw=\(escape(event.charactersIgnoringModifiers ?? ""))", "rep=\(event.isARepeat ? 1 : 0)",
            ]
        case .flagsChanged:
            parts.append("kc=\(event.keyCode)")
        case .leftMouseDown, .leftMouseUp, .rightMouseDown, .rightMouseUp, .otherMouseDown, .otherMouseUp:
            parts += ["cc=\(event.clickCount)", "at=\(point(event.locationInWindow))", "n=\(event.eventNumber)"]
        case .leftMouseDragged, .rightMouseDragged, .otherMouseDragged, .mouseMoved, .mouseEntered, .mouseExited:
            parts.append("at=\(point(event.locationInWindow))")
        case .scrollWheel:
            parts += [
                "at=\(point(event.locationInWindow))", "dy=\(event.scrollingDeltaY)",
                "ph=\(event.phase.rawValue)/\(event.momentumPhase.rawValue)",
            ]
        default:
            if event.type == .appKitDefined || event.type == .systemDefined || event.type == .applicationDefined {
                parts.append("sub=\(event.subtype.rawValue)")
            }
        }
        return parts.joined(separator: " ")
    }

    static func hex(_ value: UInt) -> String { String(value & 0xFFFF_0000, radix: 16) }
    static func point(_ p: NSPoint) -> String {
        guard p.x.isFinite, p.y.isFinite else { return "nan" }
        return "\(Int(p.x)),\(Int(p.y))"
    }
}

func now() -> Int { Int(Date().timeIntervalSince1970 * 1_000) }

/// One line, whatever the text holds.
func escape(_ text: String) -> String {
    var out = ""
    for scalar in text.unicodeScalars {
        switch scalar {
        case " ": out += "\\s"
        case "\n": out += "\\n"
        case "\r": out += "\\r"
        case "\t": out += "\\t"
        case "\\": out += "\\\\"
        default:
            if scalar.value < 0x20 || (0xF700...0xF8FF).contains(scalar.value) {
                out += "\\u{\(String(scalar.value, radix: 16))}"
            } else {
                out.unicodeScalars.append(scalar)
            }
        }
    }
    return out
}

/// A text view that logs its whole text and any marked (composing) range after each change, so a
/// case reads exactly what landed, including an input method's half-typed text.
final class EchoText: NSTextView {
    var file = "echo.log"
    var name = "text"

    override func didChangeText() {
        super.didChangeText()
        note()
    }

    override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange)
        note()
    }

    override func unmarkText() {
        super.unmarkText()
        note()
    }

    func note() {
        let marked = hasMarkedText() ? "\(markedRange().location),\(markedRange().length)" : "-"
        let selected = "\(selectedRange().location),\(selectedRange().length)"
        append(file, "text \(now()) \(name) marked=\(marked) sel=\(selected) \(escape(string))")
    }
}

/// A plain surface for pointer input: it takes the first click and logs what reaches it. It names
/// itself to Accessibility so an agent can find it, but offers no press, so a click is a click.
final class Surface: NSView {
    /// The agent's surface takes keyboard focus when clicked, like most controls; the person's does
    /// not, so their typing stays in their text view.
    var takesFocus = true
    override var acceptsFirstResponder: Bool { takesFocus }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemTeal.withAlphaComponent(0.3).setFill()
        bounds.fill()
    }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { "Pointer surface" }
    override func mouseDown(with event: NSEvent) {}
    override func rightMouseDown(with event: NSEvent) {}
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(
            NSTrackingArea(
                rect: bounds, options: [.mouseEnteredAndExited, .mouseMoved, .activeAlways, .cursorUpdate],
                owner: self))
    }
    override func cursorUpdate(with event: NSEvent) { NSCursor.crosshair.set() }
}

/// Drag and drop inside the person's app: a source that starts a real dragging session with a
/// string, and a target that logs what is dropped on it.
final class DragSource: NSView, NSDraggingSource {
    var file = "target.log"
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemOrange.setFill()
        bounds.fill()
    }
    override func mouseDown(with event: NSEvent) {}
    override func mouseDragged(with event: NSEvent) {
        let item = NSDraggingItem(pasteboardWriter: "dragged-token" as NSString)
        item.setDraggingFrame(bounds, contents: nil)
        beginDraggingSession(with: [item], event: event, source: self)
        append(file, "drag \(now()) begin")
    }
    func draggingSession(_ session: NSDraggingSession, sourceOperationMaskFor context: NSDraggingContext)
        -> NSDragOperation
    { .copy }
    func draggingSession(_ session: NSDraggingSession, endedAt screenPoint: NSPoint, operation: NSDragOperation) {
        append(file, "drag \(now()) ended op=\(operation.rawValue)")
    }
}

final class DropTarget: NSView {
    var file = "target.log"
    override init(frame: NSRect) {
        super.init(frame: frame)
        registerForDraggedTypes([.string])
    }
    required init?(coder: NSCoder) { nil }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.systemGreen.setFill()
        bounds.fill()
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation { .copy }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let text = sender.draggingPasteboard.string(forType: .string) ?? "?"
        append(file, "drop \(now()) \(text)")
        return true
    }
}

/// The agent's app. Its windows stay behind the person's app; everything it receives is logged.
final class EchoPad: NSObject, NSApplicationDelegate {
    var windows: [NSWindow] = []
    let log = EchoLog(file: "echo.log")

    func applicationDidFinishLaunching(_ notification: Notification) {
        log.start()
        // ECHO_ORIGIN="x,y" puts the window elsewhere (Cocoa points), for example on another
        // display, where Stage Manager keeps it on screen while the person's app is in front.
        let origin = (ProcessInfo.processInfo.environment["ECHO_ORIGIN"] ?? "380,160").split(separator: ",")
            .compactMap { Double($0) }
        let main = NSWindow(
            contentRect: NSRect(x: origin.first ?? 380, y: origin.last ?? 160, width: 520, height: 460),
            styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        main.title = "Echo Pad"
        let content = main.contentView!
        let text = EchoText(frame: NSRect(x: 10, y: 300, width: 500, height: 150))
        text.name = "main"
        text.isAutomaticQuoteSubstitutionEnabled = false
        text.isAutomaticDashSubstitutionEnabled = false
        text.isAutomaticTextReplacementEnabled = false
        text.isAutomaticSpellingCorrectionEnabled = false
        text.setAccessibilityLabel("Echo text")
        content.addSubview(text)
        let button = NSButton(title: "Echo", target: self, action: #selector(pressed))
        button.frame = NSRect(x: 10, y: 260, width: 100, height: 30)
        content.addSubview(button)
        let surface = Surface(frame: NSRect(x: 120, y: 160, width: 390, height: 130))
        content.addSubview(surface)
        let scroll = NSScrollView(frame: NSRect(x: 10, y: 10, width: 500, height: 140))
        scroll.hasVerticalScroller = true
        let tall = EchoText(frame: NSRect(x: 0, y: 0, width: 480, height: 2_000))
        tall.name = "tall"
        tall.string = (1...200).map { "line \($0)" }.joined(separator: "\n")
        tall.isEditable = false
        tall.setAccessibilityLabel("Tall text")
        scroll.documentView = tall
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification, object: scroll.contentView, queue: .main
        ) { [weak scroll] _ in
            append("echo.log", "scrolled \(now()) y=\(Int(scroll?.contentView.bounds.origin.y ?? -1))")
        }
        content.addSubview(scroll)
        main.makeFirstResponder(text)

        let second = NSWindow(
            contentRect: NSRect(x: main.frame.maxX + 20, y: main.frame.minY, width: 360, height: 200),
            styleMask: [.titled], backing: .buffered, defer: false)
        second.title = "Echo Pad Two"
        let other = EchoText(frame: NSRect(x: 10, y: 10, width: 340, height: 180))
        other.name = "two"
        other.setAccessibilityLabel("Second text")
        second.contentView?.addSubview(other)
        second.makeFirstResponder(other)

        let menu = NSMenu(title: "Echo")
        menu.addItem(withTitle: "Echo Item", action: #selector(menuItem), keyEquivalent: "e")
        let top = NSMenuItem(title: "Echo", action: nil, keyEquivalent: "")
        top.submenu = menu
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        let editItem = NSMenuItem(title: "Edit", action: nil, keyEquivalent: "")
        editItem.submenu = edit
        let bar = NSMenu()
        bar.addItem(NSMenuItem(title: "Echo Pad", action: nil, keyEquivalent: ""))
        bar.addItem(editItem)
        bar.addItem(top)
        NSApp.mainMenu = bar

        // A palette AppKit hides while the app is not active: it must stay hidden while an agent works
        // in the app behind the person's, or it would cover what the person is doing.
        let palette = NSPanel(
            contentRect: NSRect(x: main.frame.minX, y: main.frame.maxY + 10, width: 200, height: 80),
            styleMask: [.titled, .utilityWindow], backing: .buffered, defer: false)
        palette.title = "Echo Palette"
        palette.hidesOnDeactivate = true
        palette.isFloatingPanel = true
        palette.orderFront(nil)
        var shown: Bool?
        Timer.scheduledTimer(withTimeInterval: 0.01, repeats: true) { _ in
            let visible = palette.isVisible && palette.occlusionState.contains(.visible)
            if visible != shown {
                shown = visible
                append("echo.log", "palette \(now()) \(visible ? 1 : 0)")
            }
        }

        windows = [main, second, palette]
        // Second first, so the main window is the app's key window when it is behind.
        // ECHO_FRONT=1 starts it in front once, so its window has a stage of its own; the person's
        // app is opened after it.
        if ProcessInfo.processInfo.environment["ECHO_FRONT"] == "1" {
            second.orderFront(nil)
            main.makeKeyAndOrderFront(nil)
            NSApp.activate()
        } else {
            second.orderBack(nil)
            main.orderBack(nil)
            main.makeKey()
        }
    }

    @objc func pressed() { append("echo.log", "pressed \(now())") }
    @objc func menuItem() { append("echo.log", "menuitem \(now())") }
}

/// The person's app gets the same log as the agent's, plus a drag source and a drop target.
func addPersonExtras(to window: NSWindow, text: NSTextView) {
    let content = window.contentView!
    let source = DragSource(frame: NSRect(x: 10, y: 10, width: 60, height: 40))
    let target = DropTarget(frame: NSRect(x: 400, y: 10, width: 90, height: 40))
    // Clicks land here: a text view tracks a click in a loop of its own, which hides its mouse-up
    // from the app's event log.
    let surface = Surface(frame: NSRect(x: 90, y: 42, width: 290, height: 16))
    surface.takesFocus = false
    content.addSubview(surface)
    let secure = NSSecureTextField(frame: NSRect(x: 90, y: 15, width: 290, height: 24))
    secure.placeholderString = "password"
    content.addSubview(source)
    content.addSubview(target)
    content.addSubview(secure)
    // The person clicks into the password field (macOS turns secure input on) and back out into the
    // text view; each move is logged with whether secure input is on.
    NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) {
        _ in
        let state = IsSecureEventInputEnabled()
        if state != secureShown {
            secureShown = state
            append("target.log", "secure \(now()) \(state ? 1 : 0)")
        }
    }
}

private var secureShown = false

// The person's input, as hardware posts it.

/// The window server's topmost window at a screen point (top-left origin), with its owner.
func topWindow(at point: CGPoint) -> (owner: pid_t, number: Int)? {
    let windows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
        as? [[String: Any]] ?? []
    for window in windows {
        guard (window[kCGWindowLayer as String] as? Int) == 0,
            let bounds = window[kCGWindowBounds as String] as? [String: Double],
            let pid = window[kCGWindowOwnerPID as String] as? pid_t
        else { continue }
        let rect = CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
        // Front Desk's cursor is drawn in transparent windows that let clicks through.
        if (window[kCGWindowOwnerName as String] as? String) == "computer-use-engine" { continue }
        if (window[kCGWindowAlpha as String] as? Double ?? 1) == 0 { continue }
        if rect.contains(point) { return (pid, window[kCGWindowNumber as String] as? Int ?? 0) }
    }
    return nil
}

/// Exits 3 (a gap, never a result) unless the person's stand-in's window is topmost at every point:
/// the person's click would land in someone's real app, or in the agent's.
func requireStandInAt(_ points: [CGPoint]) {
    for point in points {
        let owner = topWindow(at: point)?.owner
        let bundle = owner.flatMap { NSRunningApplication(processIdentifier: $0)?.bundleIdentifier } ?? "nothing"
        guard bundle == personStandIn else {
            FileHandle.standardError.write(Data("not clicking: \(bundle) is at \(point)\n".utf8))
            exit(3)
        }
    }
}

func mouse(_ type: CGEventType, _ point: CGPoint, count: Int = 1) {
    let event = CGEvent(mouseEventSource: hid, mouseType: type, mouseCursorPosition: point, mouseButton: .left)
    event?.setIntegerValueField(.mouseEventClickState, value: Int64(count))
    event?.post(tap: .cghidEventTap)
}

func withPointerPutBack(_ body: () -> Void) {
    let before = CGEvent(source: nil)?.location ?? .zero
    body()
    usleep(50_000)
    CGWarpMouseCursorPosition(before)
    CGAssociateMouseAndMouseCursorPosition(1)
}

func hidClick(_ point: CGPoint, count: Int) {
    // The first click into the person's app is the one that brings it forward (an accessory app is
    // not brought forward by opening it), so only the window under the point is checked then.
    if ProcessInfo.processInfo.environment["FD_PERSON_CLICKS_IN"] != "1" { requireStandInInFront() }
    requireStandInAt([point])
    withPointerPutBack {
        mouse(.mouseMoved, point)
        usleep(30_000)
        for n in 1...count {
            mouse(.leftMouseDown, point, count: n)
            usleep(40_000)
            mouse(.leftMouseUp, point, count: n)
            usleep(60_000)
        }
    }
}

func hidDrag(from: CGPoint, to: CGPoint, steps: Int, holdMS: Int) {
    requireStandInInFront()
    requireStandInAt([from, to])
    withPointerPutBack {
        mouse(.mouseMoved, from)
        usleep(30_000)
        mouse(.leftMouseDown, from)
        usleep(80_000)
        for step in 1...max(steps, 1) {
            let t = Double(step) / Double(max(steps, 1))
            let point = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
            mouse(.leftMouseDragged, point)
            usleep(useconds_t(max(holdMS, 0) * 1_000 / max(steps, 1)))
        }
        usleep(80_000)
        mouse(.leftMouseUp, to)
    }
}

func hidRightClick(_ point: CGPoint) {
    requireStandInInFront()
    requireStandInAt([point])
    let before = CGEvent(source: nil)?.location ?? .zero
    for type in [CGEventType.mouseMoved, .rightMouseDown, .rightMouseUp] {
        CGEvent(mouseEventSource: hid, mouseType: type, mouseCursorPosition: point, mouseButton: .right)?
            .post(tap: .cghidEventTap)
        usleep(40_000)
    }
    // The menu is open now; the pointer goes back only after it closes (a moved pointer would hover
    // its items), so it is not put back here: `hid-keys 53` closes it and the case moves it back.
    _ = before
}

/// Runs `command` with the person's clipboard kept in memory, and puts it back exactly afterwards,
/// whatever the command did to it. Prints whether the command left it with other content. The
/// person's clipboard never leaves this process: nothing is written to disk or printed, and the
/// command's own output is not passed on (it could quote the clipboard).
func clipGuard(_ arguments: [String]) -> Int32 {
    let board = NSPasteboard.general
    func read() -> [[NSPasteboard.PasteboardType: Data]] {
        (board.pasteboardItems ?? []).map { item in
            var types: [NSPasteboard.PasteboardType: Data] = [:]
            for type in item.types { types[type] = item.data(forType: type) }
            return types
        }
    }
    let real = read()
    // --person TEXT: for the command's length the person's clipboard is TEXT, a stand-in, so the
    // command's output can be shown and a paste of the person's clipboard recognised.
    var command = arguments
    var standIn: String?
    if command.first == "--person", command.count > 1 {
        standIn = command[1]
        command = Array(command.dropFirst(2))
        board.clearContents()
        board.setString(standIn ?? "", forType: .string)
    }
    let saved = read()
    let process = Process()
    process.executableURL = URL(filePath: "/usr/bin/env")
    process.arguments = command
    if standIn == nil {
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
    }
    do { try process.run() } catch { return 70 }
    process.waitUntilExit()
    usleep(300_000)
    // The content, not the change count: putting a clipboard back exactly is a write too.
    let after: [[NSPasteboard.PasteboardType: Data]] = (board.pasteboardItems ?? []).map { item in
        var types: [NSPasteboard.PasteboardType: Data] = [:]
        for type in item.types { types[type] = item.data(forType: type) }
        return types
    }
    let changed = after != saved
    var restored = true
    if changed || standIn != nil {
        board.clearContents()
        let items = real.map { types in
            let item = NSPasteboardItem()
            for (type, data) in types { item.setData(data, forType: type) }
            return item
        }
        restored = items.isEmpty || board.writeObjects(items)
    }
    print("changed=\(changed ? 1 : 0) restored=\(restored ? 1 : 0) status=\(process.terminationStatus)")
    return 0
}

func hidScroll(_ point: CGPoint, lines: Int32, count: Int) {
    requireStandInInFront()
    requireStandInAt([point])
    withPointerPutBack {
        mouse(.mouseMoved, point)
        usleep(30_000)
        for _ in 0..<count {
            let event = CGEvent(scrollWheelEvent2Source: hid, units: .line, wheelCount: 1, wheel1: lines, wheel2: 0, wheel3: 0)
            event?.location = point
            event?.post(tap: .cghidEventTap)
            usleep(20_000)
        }
    }
}

let modifierKeys: [String: (CGKeyCode, CGEventFlags)] = [
    "shift": (56, .maskShift), "cmd": (55, .maskCommand), "option": (58, .maskAlternate),
    "ctrl": (59, .maskControl), "fn": (63, .maskSecondaryFn), "caps": (57, .maskAlphaShift),
]

/// Holds the modifiers as the person, for `seconds`, then lets go. The HID state is what macOS
/// reads for "which keys are down": a held key changes it, and a posted event made from it would
/// carry them unless it sets its own flags.
func hidFlags(_ names: [String], seconds: Double) {
    requireStandInInFront()
    var flags: CGEventFlags = []
    let keys = names.compactMap { modifierKeys[$0] }
    for (code, flag) in keys {
        flags.insert(flag)
        let event = CGEvent(keyboardEventSource: hid, virtualKey: code, keyDown: true)
        event?.type = .flagsChanged
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        usleep(20_000)
    }
    usleep(useconds_t(seconds * 1_000_000))
    for (code, flag) in keys.reversed() {
        flags.remove(flag)
        let event = CGEvent(keyboardEventSource: hid, virtualKey: code, keyDown: false)
        event?.type = .flagsChanged
        event?.flags = flags
        event?.post(tap: .cghidEventTap)
        usleep(20_000)
    }
}

/// Exits 3 when a modifier is down in the HID state: a key posted now would make a chord, and a
/// chord can be a shortcut of the whole Mac (Stop, Spotlight, Mission Control), not the stand-in's.
func requireNoModifierHeld() {
    let held: CGEventFlags = [.maskShift, .maskControl, .maskAlternate, .maskCommand, .maskSecondaryFn]
    guard CGEventSource.flagsState(.hidSystemState).isDisjoint(with: held) else {
        FileHandle.standardError.write(Data("not typing: a modifier is held, a key would make a chord\n".utf8))
        exit(3)
    }
}

func hidKeys(_ codes: [CGKeyCode]) {
    for code in codes {
        requireStandInInFront()
        requireNoModifierHeld()
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: hid, virtualKey: code, keyDown: down)
            // Flags set by hand: an event made from the HID state carries the state's flags, and a
            // function key's would leave Fn held in it after the key is up.
            event?.flags = []
            event?.post(tap: .cghidEventTap)
            usleep(40_000)
        }
    }
}

/// Turns the keyboard's Caps Lock on or off, as its key does: the HID system's lock state, which
/// every app and every posted event made from the HID state sees.
func capsLock(_ on: Bool?) -> Int32 {
    let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching(kIOHIDSystemClass))
    guard service != 0 else { return 2 }
    defer { IOObjectRelease(service) }
    var connect: io_connect_t = 0
    guard IOServiceOpen(service, mach_task_self_, UInt32(kIOHIDParamConnectType), &connect) == KERN_SUCCESS else {
        return 2
    }
    defer { IOServiceClose(connect) }
    if let on {
        guard IOHIDSetModifierLockState(connect, Int32(kIOHIDCapsLockState), on) == KERN_SUCCESS else { return 1 }
    }
    var state = false
    IOHIDGetModifierLockState(connect, Int32(kIOHIDCapsLockState), &state)
    print(state ? "on" : "off")
    return 0
}

// Probes.

/// The window server's count of cursor image changes: it moves when anything sets the cursor.
let cursorSeed: () -> Int32 = {
    typealias Seed = @convention(c) () -> Int32
    guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGSCurrentCursorSeed") else { return { -1 } }
    let seed = unsafeBitCast(symbol, to: Seed.self)
    return { seed() }
}()

func sample(_ path: String) -> Never {
    FileManager.default.createFile(atPath: path, contents: nil)
    guard let file = FileHandle(forWritingAtPath: path) else { exit(73) }
    file.seekToEndOfFile()
    var last: [String: String] = [:]
    func note(_ what: String, _ value: String) {
        guard last[what] != value else { return }
        last[what] = value
        file.write(Data("\(now()) \(what) \(value)\n".utf8))
    }
    let timer = Timer(timeInterval: 0.002, repeats: true) { _ in
        let location = CGEvent(source: nil)?.location ?? .zero
        note("pointer", "\(Int(location.x * 10)),\(Int(location.y * 10))")
        note("hid", String(CGEventSource.flagsState(.hidSystemState).rawValue & 0xFFFF_0000, radix: 16))
        note("session", String(CGEventSource.flagsState(.combinedSessionState).rawValue & 0xFFFF_0000, radix: 16))
        note("buttons", "\(CGEventSource.buttonState(.combinedSessionState, button: .left) ? 1 : 0)")
        note("menubar", "\(NSWorkspace.shared.menuBarOwningApplication?.processIdentifier ?? -1)")
        note("front", "\(NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1)")
        note("cursor", "\(cursorSeed())")
        note("clipboard", "\(NSPasteboard.general.changeCount)")
    }
    RunLoop.main.add(timer, forMode: .common)
    RunLoop.main.run()
    exit(0)
}

/// An app's window frame by title, in screen points from the top left (the window server's own).
func frame(_ pid: pid_t, _ title: String) -> CGRect? {
    let windows = CGWindowListCopyWindowInfo([.optionAll], kCGNullWindowID) as? [[String: Any]] ?? []
    for window in windows
    where window[kCGWindowOwnerPID as String] as? pid_t == pid && window[kCGWindowName as String] as? String == title {
        guard let bounds = window[kCGWindowBounds as String] as? [String: Double] else { continue }
        return CGRect(x: bounds["X"] ?? 0, y: bounds["Y"] ?? 0, width: bounds["Width"] ?? 0, height: bounds["Height"] ?? 0)
    }
    return nil
}

func inputSourceID(_ source: TISInputSource) -> String {
    guard let pointer = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return "-" }
    return Unmanaged<CFString>.fromOpaque(pointer).takeUnretainedValue() as String
}

func inputSource(_ id: String?) -> Int32 {
    let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    guard let id else {
        print(inputSourceID(current))
        return 0
    }
    let all = TISCreateInputSourceList([kTISPropertyInputSourceID: id] as CFDictionary, true)?.takeRetainedValue()
        as? [TISInputSource] ?? []
    guard let source = all.first else {
        FileHandle.standardError.write(Data("no input source \(id)\n".utf8))
        return 2
    }
    var status = TISEnableInputSource(source)
    if status == noErr { status = TISSelectInputSource(source) }
    // An input method that was just turned on starts its own process first; selecting it before
    // then is accepted and does nothing. So the selection is checked, and made again, for 3 s.
    for _ in 0..<30 where status == noErr {
        if inputSourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue()) == id { break }
        usleep(100_000)
        status = TISSelectInputSource(source)
    }
    let now = inputSourceID(TISCopyCurrentKeyboardInputSource().takeRetainedValue())
    print("\(inputSourceID(current)) -> \(id): \(status), now \(now)")
    return status == noErr && now == id ? 0 : 1
}

func inputSourceOff(_ id: String) -> Int32 {
    let all = TISCreateInputSourceList([kTISPropertyInputSourceID: id] as CFDictionary, true)?.takeRetainedValue()
        as? [TISInputSource] ?? []
    guard let source = all.first else { return 2 }
    return TISDisableInputSource(source) == noErr ? 0 : 1
}

func echoCommand(_ arguments: [String]) -> Bool {
    func number(_ index: Int) -> Double {
        guard index < arguments.count, let value = Double(arguments[index]) else { exit(64) }
        return value
    }
    switch arguments.first {
    case "sample":
        guard arguments.count == 2 else { exit(64) }
        sample(arguments[1])
    case "hid-flags":
        guard arguments.count == 3 else { exit(64) }
        hidFlags(arguments[1].split(separator: ",").map(String.init), seconds: number(2))
    case "hid-click":
        hidClick(CGPoint(x: number(1), y: number(2)), count: arguments.count > 3 ? Int(number(3)) : 1)
    case "hid-drag":
        hidDrag(
            from: CGPoint(x: number(1), y: number(2)), to: CGPoint(x: number(3), y: number(4)), steps: Int(number(5)),
            holdMS: Int(number(6)))
    case "hid-rclick":
        hidRightClick(CGPoint(x: number(1), y: number(2)))
    case "clip-guard":
        exit(clipGuard(Array(arguments.dropFirst())))
    case "hid-scroll":
        hidScroll(CGPoint(x: number(1), y: number(2)), lines: Int32(number(3)), count: Int(number(4)))
    case "hid-keys":
        guard arguments.count == 2 else { exit(64) }
        hidKeys(arguments[1].split(separator: ",").compactMap { CGKeyCode($0) })
    case "frame":
        guard arguments.count == 3, let pid = pid_t(arguments[1]), let rect = frame(pid, arguments[2]) else { exit(1) }
        print("\(Int(rect.minX)) \(Int(rect.minY)) \(Int(rect.width)) \(Int(rect.height))")
    case "input-source":
        exit(inputSource(arguments.count > 1 ? arguments[1] : nil))
    case "echo-origin":
        // A point on the second display, if there is one: Stage Manager keeps a window there on
        // screen while the person's app is in front on the first.
        let screens = NSScreen.screens
        let frame = screens.count > 1 ? screens[1].frame : nil
        print(frame.map { "\(Int($0.minX) + 100),\(Int($0.minY) + 100)" } ?? "380,160")
    case "front-process":
        // The window server's front process next to the workspace's front app: they differ while an
        // accessory app is in front.
        typealias Get = @convention(c) (UnsafeMutableRawPointer) -> Int32
        typealias PID = @convention(c) (UnsafeRawPointer, UnsafeMutablePointer<pid_t>) -> Int32
        guard let sky = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY),
            let get = dlsym(sky, "SLPSGetFrontProcess"),
            let pidOf = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessPID")
        else { exit(1) }
        var psn = [UInt32](repeating: 0, count: 2)
        let status = psn.withUnsafeMutableBytes { unsafeBitCast(get, to: Get.self)($0.baseAddress!) }
        var pid: pid_t = 0
        _ = psn.withUnsafeBytes { unsafeBitCast(pidOf, to: PID.self)($0.baseAddress!, &pid) }
        let workspace = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
        print("windowserver=\(status == 0 ? pid : -1) workspace=\(workspace)")
    case "caps":
        exit(capsLock(arguments.count > 1 ? arguments[1] == "on" : nil))
    case "input-source-off":
        guard arguments.count == 2 else { exit(64) }
        exit(inputSourceOff(arguments[1]))
    default:
        return false
    }
    return true
}
