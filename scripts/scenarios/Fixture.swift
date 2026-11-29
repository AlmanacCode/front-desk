// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Carbon
import SwiftUI
import WebKit

let args = CommandLine.arguments
func write(_ value: String, to url: URL) {
    do { try value.write(to: url, atomically: true, encoding: .utf8) }
    catch { fatalError("fixture state: \(error)") }
}

final class Canvas: NSView {
    var acceptsInactivePress = false
    var clicks = 0
    var drags = 0
    private var down: NSPoint?

    override func draw(_ rect: NSRect) {
        NSColor.systemBlue.setFill()
        bounds.fill()
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        acceptsInactivePress || super.acceptsFirstMouse(for: event)
    }

    override func mouseDown(with event: NSEvent) { down = event.locationInWindow }
    override func mouseUp(with event: NSEvent) {
        guard let down else { return }
        let up = event.locationInWindow
        if hypot(up.x - down.x, up.y - down.y) > 20 { drags += 1 } else { clicks += 1 }
        self.down = nil
    }
}

struct FixtureToggleView: View {
    let record: (Bool) -> Void
    @State private var selected = false

    var body: some View {
        VStack {
            Button("Scenario SwiftUI Toggle") {
                selected.toggle()
                record(selected)
            }
            if selected { Text("Scenario SwiftUI Selected") }
        }
        .frame(width: 400, height: 200)
    }
}

// Accessibility providers can include the control itself among its children.
final class RepeatedButton: NSButton {
    override func accessibilityChildren() -> [Any]? { [self] }
}

// A custom accessibility provider can spend most of a window-listing deadline on child roles.
final class SlowRoleButton: NSButton {
    override func accessibilityRole() -> NSAccessibility.Role? {
        Thread.sleep(forTimeInterval: 0.014)
        return super.accessibilityRole()
    }
}

final class Pad: NSObject {
    let window: NSWindow
    let text = NSTextView(frame: NSRect(x: 20, y: 90, width: 520, height: 270))
    let secret = NSSecureTextField(frame: NSRect(x: 20, y: 8, width: 300, height: 28))
    let canvas = Canvas(frame: NSRect(x: 160, y: 45, width: 300, height: 40))
    let button: NSButton
    var recordPress: ((Int) -> Void)?
    var presses = 0
    var quitAfterStamp = false
    var web: WKWebView?
    var hosting: NSHostingView<FixtureToggleView>?
    var panel: NSSavePanel?
    var alert: NSAlert?
    var popover: NSPopover?
    var list: NSScrollView?
    var rows: NSTextField?
    var sheetResult = ""

    init(_ title: String, origin: NSPoint) {
        window = NSWindow(
            contentRect: NSRect(origin: origin, size: NSSize(width: 560, height: 380)),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        button = NSButton(title: "Stamp \(title)", target: nil, action: nil)
        super.init()
        window.title = title
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]
        text.setAccessibilityLabel("Scenario Editor")
        text.isRichText = true
        text.isAutomaticQuoteSubstitutionEnabled = true
        secret.setAccessibilityLabel("Scenario Password")
        button.target = self
        button.action = #selector(stamp)
        let context = NSMenu()
        context.addItem(withTitle: "Sample Context Stamp", action: #selector(stamp), keyEquivalent: "").target = self
        button.menu = context
        button.frame = NSRect(x: 20, y: 45, width: 130, height: 35)
        for view in [text, secret, canvas, button] { window.contentView?.addSubview(view) }
        window.initialFirstResponder = text
    }

    @objc func stamp() {
        presses += 1
        recordPress?(presses)
        if quitAfterStamp { DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { NSApp.terminate(nil) } }
    }

    func openPanel(save: Bool, directory: URL) {
        guard panel == nil else { return }
        let picker = save ? NSSavePanel() : NSOpenPanel()
        picker.directoryURL = directory
        if save { picker.nameFieldStringValue = "fixture-result.txt" }
        panel = picker
        picker.beginSheetModal(for: window) { [weak self] result in
            if result == .OK, let url = picker.url, url.deletingLastPathComponent().path == directory.path {
                if save { write("saved exactly once", to: url) }
                self?.sheetResult = url.lastPathComponent
            } else {
                self?.sheetResult = result == .OK ? "outside-fixture" : "cancel"
            }
            self?.panel = nil
        }
    }

    func sheet() {
        let dialog = NSAlert()
        dialog.messageText = "Scenario Confirmation"
        dialog.addButton(withTitle: "Cancel Sample")
        alert = dialog
        dialog.beginSheetModal(for: window) { [weak self] _ in
            self?.sheetResult = "cancel"
            self?.alert = nil
        }
    }

    func showPopover() {
        let body = NSViewController()
        body.view = NSView(frame: NSRect(x: 0, y: 0, width: 220, height: 100))
        let picker = NSDatePicker(frame: NSRect(x: 20, y: 25, width: 170, height: 30))
        picker.setAccessibilityLabel("Scenario Date")
        body.view.addSubview(picker)
        let popover = NSPopover()
        popover.contentViewController = body
        popover.behavior = .transient
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .maxY)
        self.popover = popover
    }

    func showWeb(directory: URL) {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let browser = WKWebView(frame: NSRect(x: 0, y: 90, width: 560, height: 285), configuration: config)
        browser.loadFileURL(directory.appendingPathComponent("page.html"), allowingReadAccessTo: directory)
        window.contentView?.addSubview(browser)
        web = browser
    }

    func showRows() {
        let scroll = NSScrollView(frame: NSRect(x: 20, y: 92, width: 515, height: 280))
        scroll.hasVerticalScroller = true
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 490, height: 6_000))
        scroll.documentView = document
        document.addSubview(NSTextField(labelWithString: "Scenario Rows"))
        let row = NSTextField(labelWithString: "")
        row.frame = NSRect(x: 20, y: 0, width: 300, height: 24)
        document.addSubview(row)
        window.contentView?.addSubview(scroll)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 5_720))
        rows = row
        list = scroll
    }

    func refreshRow() {
        guard let scroll = list, let row = rows else { return }
        let y = scroll.contentView.bounds.minY
        row.frame.origin.y = y + 140
        let name = "Sample Row \(Int((5_720 - y) / 24))"
        // Recreate the rendered AX row when the slot changes identity.
        if name != row.stringValue {
            let replacement = NSTextField(labelWithString: name)
            replacement.frame = row.frame
            row.removeFromSuperview()
            scroll.documentView?.addSubview(replacement)
            rows = replacement
        }
    }
}

final class Fixture: NSObject, NSApplicationDelegate {
    let directory: URL
    let mode: String
    var pads: [String: Pad] = [:]
    var activations = 0
    var keys = 0
    var secure = false
    var previous: [String: String] = [:]

    init(_ directory: URL, mode: String) {
        self.directory = directory
        self.mode = mode
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let menu = NSMenu()
        let appRoot = NSMenuItem()
        appRoot.submenu = NSMenu(title: "Fixture")
        menu.addItem(appRoot)
        let root = NSMenuItem()
        menu.addItem(root)
        root.title = "Scenario"
        let submenu = NSMenu(title: "Scenario")
        let item = NSMenuItem(title: "New Sample", action: #selector(newSample), keyEquivalent: "n")
        item.target = self
        submenu.addItem(item)
        root.submenu = submenu
        NSApp.mainMenu = menu
        NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            self?.keys += 1
            if event.keyCode == 80 { return nil } // Consume the synthetic F19 typing probe without a beep.
            return event
        }
        if mode == "click-benchmark" {
            // A window-targeted event can mark AppKit active locally while another process stays in front.
            NSWorkspace.shared.notificationCenter.addObserver(
                self, selector: #selector(workspaceActivated(_:)),
                name: NSWorkspace.didActivateApplicationNotification, object: nil)
            update("foreground", NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() ? "yes" : "no")
        }
        add("Alpha")
        if mode == "click-benchmark" {
            add("Beta")
            let environment = ProcessInfo.processInfo.environment
            if let rows = Int(environment["FRONT_DESK_BENCH_ROWS"] ?? ""), rows > 0 {
                let layout = environment["FRONT_DESK_BENCH_LAYOUT"]
                addLargeTree(rows: rows, in: layout == "sibling" ? "Beta" : "Alpha", grouped: layout == "grouped")
            }
            if let pad = pads["Alpha"] {
                let frame = pad.window.frame
                let button = pad.window.convertToScreen(pad.button.convert(pad.button.bounds, to: nil))
                let x = (button.midX - frame.minX) / frame.width
                let y = (frame.maxY - button.midY) / frame.height
                update("button-center", "\(x) \(y)")
            }
            for (name, pad) in pads {
                pad.recordPress = { [directory, weak pad] count in
                    let received = DispatchTime.now().uptimeNanoseconds
                    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
                    pad?.text.string = "Confirmed stamp " + String(count)
                    write("\(count) \(received) \(front)", to: directory.appendingPathComponent(name + ".receipt"))
                }
            }
        }
        if mode == "first-mouse" { pads["Alpha"]?.canvas.acceptsInactivePress = true }
        if mode == "two" || mode == "busy-sibling" { add("Beta") }
        if mode == "busy-sibling", let sibling = pads["Beta"], let target = pads["Alpha"] {
            target.recordPress = { [weak target] count in target?.text.string = "Confirmed stamp " + String(count) }
            var ticks = 0
            Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { _ in
                ticks += 1
                self.update("sibling-ticks", String(ticks))
                sibling.window.title = "Activity " + String(ticks)
                NSAccessibility.post(element: sibling.window, notification: .titleChanged)
            }
        }
        if mode == "web" { pads["Alpha"]?.showWeb(directory: directory) }
        if mode == "rows" { pads["Alpha"]?.showRows() }
        if mode == "large", let content = pads["Alpha"]?.window.contentView {
            content.addSubview(RepeatedButton(title: "Repeated sample", target: nil, action: nil))
            addLargeTree()
        }
        if mode == "deep" { addDeepTree() }
        if mode == "swiftui", let pad = pads["Alpha"] {
            var presses = 0
            let hosting = NSHostingView(rootView: FixtureToggleView { [self] selected in
                presses += 1
                update("swiftui-presses", String(presses))
                update("swiftui-selected", String(selected))
                if FileManager.default.fileExists(atPath: directory.appendingPathComponent("open-sibling").path) {
                    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? -1
                    update("swiftui-front", String(front))
                    add("Gamma")
                }
            })
            hosting.frame = NSRect(x: 30, y: 90, width: 480, height: 220)
            pad.window.contentView?.addSubview(hosting)
            pad.hosting = hosting
            update("swiftui-selected", "false")
        }
        if mode == "remote" { pads["Alpha"]?.openPanel(save: true, directory: directory) }
        if mode == "person" { focus("Alpha") }
        write(String(getpid()), to: directory.appendingPathComponent("pid"))
        tick()
        Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [self] _ in tick() }
    }

    func applicationDidBecomeActive(_ notification: Notification) { activations += 1 }

    @objc func workspaceActivated(_ notification: Notification) {
        if let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
            app.processIdentifier == getpid()
        {
            update("foreground", "yes")
        }
    }

    @objc func newSample() { add("Gamma"); focus("Gamma", activate: false) }

    func add(_ name: String, order: Bool = true) {
        guard pads[name] == nil else { return }
        let frame = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1000, height: 800)
        let pad = Pad(name, origin: NSPoint(x: frame.midX - 280, y: frame.midY - 190))
        pads[name] = pad
        if order {
            if mode == "click-benchmark" || mode == "busy-sibling" { pad.window.orderBack(nil) } else { pad.window.orderFront(nil) }
        }
    }

    func addDeepTree() {
        guard var parent = pads["Alpha"]?.window.contentView else { return }
        for level in 1...34 {
            let child = NSView(frame: NSRect(x: 1, y: 1, width: 60, height: 60))
            child.setAccessibilityElement(true)
            child.setAccessibilityRole(.list)
            child.setAccessibilityLabel("Deep level " + String(level))
            parent.addSubview(child)
            parent = child
        }
        parent.addSubview(NSButton(title: "Deep sentinel", target: nil, action: nil))
    }

    func addLargeTree(rows: Int = 1_400, in name: String = "Alpha", grouped: Bool = false) {
        guard let pad = pads[name] else { return }
        let list = NSView(frame: NSRect(x: 0, y: 90, width: 560, height: 280))
        if grouped {
            list.setAccessibilityElement(true)
            list.setAccessibilityRole(.group)
            list.setAccessibilityLabel("Bulk controls")
        }
        for index in 1...rows {
            let row = NSButton(title: "Bulk fixture row \(index)", target: nil, action: nil)
            row.frame = NSRect(x: 20, y: 20 + index % 20 * 10, width: 300, height: 18)
            list.addSubview(row)
        }
        pad.window.contentView?.addSubview(list)
    }

    func focus(_ name: String, activate: Bool = true) {
        if activate { NSApp.activate(ignoringOtherApps: true) }
        guard let pad = pads[name] else { return }
        pad.window.makeKeyAndOrderFront(nil)
        pad.window.makeFirstResponder(pad.text)
    }

    func perform(_ command: String) {
        guard let pad = pads["Alpha"] else { return }
        switch command {
        case "slow-child-roles":
            for window in pads.values {
                for index in 1...95 {
                    let row = SlowRoleButton(title: "Slow role sample " + String(index), target: nil, action: nil)
                    window.window.contentView?.addSubview(row)
                }
            }
        case "focus": focus("Alpha")
        case "focus-beta": focus("Beta")
        case "close-alpha": pad.window.close()
        case "hide": NSApp.hide(nil)
        case "minimize": pad.window.miniaturize(nil)
        case "full-screen": pad.window.toggleFullScreen(nil)
        case "offscreen": pad.window.setFrameOrigin(NSPoint(x: -20_000, y: -20_000))
        case "tiny": pad.window.styleMask = [.borderless]; pad.window.setContentSize(NSSize(width: 20, height: 20))
        case "another-display":
            if let screen = NSScreen.screens.first(where: { $0 != pad.window.screen }) {
                pad.window.setFrameOrigin(NSPoint(x: screen.visibleFrame.minX + 20, y: screen.visibleFrame.minY + 20))
            }
        case "tab": add("Beta"); if let beta = pads["Beta"] { pad.window.addTabbedWindow(beta.window, ordered: .above) }
        case "quit-after-stamp": pad.quitAfterStamp = true
        case "close-after-stamp": pad.recordPress = { [weak pad] _ in pad?.window.close() }
        case "sheet": pad.sheet()
        case "popover": pad.showPopover()
        case "read-web-form":
            pad.web?.evaluateJavaScript("""
                JSON.stringify([document.querySelector('input').value,
                document.querySelector('input[type=password]').value.length,
                document.querySelector('output').textContent])
                """) { value, _ in
                    self.update("web-form", value as? String ?? "unavailable")
                }
        case "save": pad.openPanel(save: true, directory: directory)
        case "open": pad.openPanel(save: false, directory: directory)
        case "secure":
            pad.window.makeFirstResponder(pad.secret)
            secure = EnableSecureEventInput() == noErr
        case "unsecure":
            if secure { _ = DisableSecureEventInput() }
            secure = false
            pad.window.makeFirstResponder(pad.text)
        case "quit": if secure { _ = DisableSecureEventInput() }; NSApp.terminate(nil)
        default: fatalError("unrecognized fixture command")
        }
    }

    func update(_ key: String, _ value: String) {
        guard previous.updateValue(value, forKey: key) != value else { return }
        write(value, to: directory.appendingPathComponent(key))
    }

    func tick() {
        let control = directory.appendingPathComponent("command")
        if let command = try? String(contentsOf: control, encoding: .utf8) {
            try? FileManager.default.removeItem(at: control)
            perform(command)
        }
        for (name, pad) in pads {
            pad.refreshRow()
            update("\(name).text", pad.text.string)
            update("\(name).password-length", String(pad.secret.stringValue.utf16.count))
            update("\(name).selection", String(pad.text.selectedRange().length))
            update("\(name).presses", String(pad.presses))
            update("\(name).clicks", String(pad.canvas.clicks))
            update("\(name).drags", String(pad.canvas.drags))
            update("\(name).row", pad.rows?.stringValue ?? "")
            update("\(name).sheet", pad.sheetResult)
            update("\(name).window", String(pad.window.windowNumber))
            update("\(name).minimized", String(pad.window.isMiniaturized))
            update("\(name).full-screen", String(pad.window.styleMask.contains(.fullScreen)))
            update("\(name).visible", String(pad.window.isVisible))
            update("\(name).size", "\(Int(pad.window.frame.width)) \(Int(pad.window.frame.height))")
            if let screen = pad.window.screen, let identifier = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] {
                update("\(name).screen", "\(identifier)")
            } else { update("\(name).screen", "none") }
        }
        update("keys", String(keys))
        update("activations", String(activations))
        update("hidden", String(NSApp.isHidden))
        update("secure", String(secure))
    }
}

switch args.dropFirst().first {
case "focus":
    let front = NSWorkspace.shared.frontmostApplication?.processIdentifier ?? 0
    let handle = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)
    typealias Connection = @convention(c) () -> UInt32
    guard let handle, let connection = dlsym(handle, "SLSMainConnectionID"),
          unsafeBitCast(connection, to: Connection.self)() != 0 else {
        print("\(front) unknown")
        exit(0)
    }
    let symbol = dlsym(handle, "SLPSGetKeyFocusProcess")
    var serial = ProcessSerialNumber()
    var other = [UInt64](repeating: 0, count: 2)
    var pid: pid_t = 0
    if let symbol, let conversion = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "GetProcessPID") {
        typealias GetFocus = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutableRawPointer) -> Int32
        typealias GetPID = @convention(c) (UnsafePointer<ProcessSerialNumber>, UnsafeMutablePointer<pid_t>) -> Int32
        let status = other.withUnsafeMutableBytes { unsafeBitCast(symbol, to: GetFocus.self)(&serial, $0.baseAddress!) }
        if status == 0 { _ = unsafeBitCast(conversion, to: GetPID.self)(&serial, &pid) }
    }
    print("\(front) \(pid > 0 ? String(pid) : "unknown")")
case "where":
    let point = CGEvent(source: nil)?.location ?? .zero
    print("\(point.x) \(point.y)")
case "clipboard-count":
    print(NSPasteboard.general.changeCount)
case "screen-count":
    print(NSScreen.screens.count)
case "window-sized":
    let id = CGWindowID(args[2]) ?? 0
    let windows = CGWindowListCopyWindowInfo(.optionIncludingWindow, id) as? [[String: Any]] ?? []
    let row = windows.first { ($0[kCGWindowNumber as String] as? UInt32) == id }
    if let bounds = row?[kCGWindowBounds as String] as? [String: Any],
        let width = bounds["Width"] as? Int, let height = bounds["Height"] as? Int {
        print("\(width) \(height)")
    } else { print("unavailable") }
case "window-onscreen":
    let id = CGWindowID(args[2]) ?? 0
    let current = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
    print(current.contains { ($0[kCGWindowNumber as String] as? UInt32) == id })
case "executable":
    var path = [CChar](repeating: 0, count: 4096)
    if proc_pidpath(pid_t(args[2]) ?? 0, &path, UInt32(path.count)) > 0 {
        print(String(cString: path))
    } else { exit(1) }
case "session-state":
    let session = CGSessionCopyCurrentDictionary() as NSDictionary?
    let locked = (session?["CGSSessionScreenIsLocked"] as? Bool) == true
    let console = (session?["kCGSSessionOnConsoleKey"] as? Bool) == true
    print(locked ? "locked" : console ? "unlocked" : "other-user")
case "probe":
    let pid = pid_t(args[2]) ?? 0
    guard pid > 1, CGPreflightPostEventAccess() else { exit(77) }
    let code: CGKeyCode = 80
    for down in [true, false] {
        CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: down)?.postToPid(pid)
    }
case "self-check":
    print("fixture helper linked")
default:
    guard args.count == 3 else { exit(64) }
    let fixture = Fixture(URL(fileURLWithPath: args[1], isDirectory: true), mode: args[2])
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    app.delegate = fixture
    app.run()
}
