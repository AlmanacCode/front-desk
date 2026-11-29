// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

public import Core
public import Foundation
public import Wire

/// The engine's tools, one call per method. Every call names the session's agent cursor (its
/// public session label), so the cursor glides to each target before the input lands.
extension CuaDriverEngine {
    public func apps(deadline: Deadline) async throws(EngineError) -> [App] {
        let result = try await callTool("list_apps", [:], deadline)
        return (result["structuredContent"]?["apps"]?.arrayValue ?? []).compactMap { row in
            guard let name = row["name"]?.stringValue else { return nil }
            let running = row["running"]?.boolValue == true
            let pid = running ? row["pid"]?.numberValue.map { Int32($0) } : nil
            return App(
                pid: pid ?? App.notRunning, name: name, bundleID: row["bundle_id"]?.stringValue,
                path: row["launch_path"]?.stringValue)
        }
    }

    public func windows(of pid: Int32, deadline: Deadline) async throws(EngineError) -> [WindowListing] {
        let result = try await callTool("list_windows", ["pid": .number(Double(pid))], deadline)
        let listings = Self.listings(result).filter { $0.window.pid == pid }
        // An app that quit lists no windows, as an app with none open does; only one of them can
        // open a window from its menu.
        if listings.isEmpty, !Self.isRunning(pid) { throw .refused(.appGone) }
        return listings
    }

    /// Ordinary windows only: layer 0 and bigger than a point, which leaves out the helper windows
    /// apps keep for menus, panels' accessories and drag images.
    static func listings(_ result: JSONValue) -> [WindowListing] {
        (result["structuredContent"]?["windows"]?.arrayValue ?? []).compactMap { row in
            guard row["layer"]?.numberValue.map({ $0 == 0 }) != false, let number = row["window_id"]?.numberValue,
                let pid = row["pid"]?.numberValue, let frame = ElementRecords.frame(row["bounds"]),
                frame.width > 1, frame.height > 1
            else { return nil }
            let window = Window(
                pid: Int32(pid), number: Int(number), title: row["title"]?.stringValue, frame: frame)
            return WindowListing(
                window: window, zIndex: row["z_index"]?.numberValue.map(Int.init),
                onScreen: row["is_on_screen"]?.boolValue == true)
        }
    }

    public func launch(_ app: App, deadline: Deadline) async throws(EngineError) -> App {
        var arguments: [String: JSONValue] = [:]
        if let bundleID = app.bundleID {
            arguments["bundle_id"] = .string(bundleID)
        } else {
            arguments["name"] = .string(app.path ?? app.name)
        }
        let result = try await callTool("launch_app", arguments, deadline)
        let structured = result["structuredContent"]
        guard let pid = structured?["pid"]?.numberValue, pid > 0 else { throw .refused(.appNotFound) }
        return App(
            pid: Int32(pid), name: structured?["name"]?.stringValue ?? app.name,
            bundleID: structured?["bundle_id"]?.stringValue ?? app.bundleID, path: app.path)
    }

    public func read(_ window: Window, nameTag: String, deadline: Deadline) async throws(EngineError) -> WindowRead {
        let result = try await callTool(
            "get_window_state",
            [
                "pid": .number(Double(window.pid)), "window_id": .number(Double(window.number)),
                "tree_format": .string("elements"), "include_screenshot": .bool(false),
                "max_elements": .number(Double(Limits.readElements)),
                "timeout_ms": .number(Double(Timing.readWalk.timeInterval * 1000)), "session": .string(nameTag),
            ], deadline)
        guard let structured = result["structuredContent"] else { throw .refused(.other(code: "no_structured")) }
        guard structured["pid"]?.numberValue == Double(window.pid),
            structured["window_id"]?.numberValue == Double(window.number)
        else { throw .appUnavailable }
        switch structured["observation_code"]?.stringValue {
        case "screen_locked": throw .refused(.screenLocked)
        case "app_not_responding": throw .appUnavailable
        case "ax_window_unresolved": throw .refused(.notReachable)
        default: break
        }
        return ElementRecords.read(structured, window: window)
    }

    public func screenshot(
        _ window: Window, nameTag: String, file: URL, longestSide: Int, deadline: Deadline
    ) async throws(EngineError) -> ScreenshotFile {
        let capture = try await captureWindow(for: window, deadline: deadline)
        let result = try await callTool(
            "get_window_state",
            [
                "pid": .number(Double(capture.pid)), "window_id": .number(Double(capture.number)),
                "include_accessibility_tree": .bool(false),
                "screenshot_out_file": .string(file.path(percentEncoded: false)),
                "screenshot_format": .string("jpeg"), "screenshot_quality": .number(80),
                "max_image_dimension": .number(Double(longestSide)), "session": .string(nameTag),
            ], deadline)
        let structured = result["structuredContent"]
        guard let path = structured?["screenshot_file_path"]?.stringValue,
            let width = structured?["screenshot_width"]?.numberValue.flatMap(Int.init(exactly:)), width > 0,
            let height = structured?["screenshot_height"]?.numberValue.flatMap(Int.init(exactly:)), height > 0
        else { throw .refused(.other(code: "no_screenshot")) }
        captures[nameTag, default: [:]][window] = PixelCapture(
            window: capture, width: width, height: height,
            capturedFrame: ElementRecords.frame(structured?["window_bounds"]))
        return ScreenshotFile(path: path, width: width, height: height)
    }

    /// The window to photograph and to send pixel input to. A sandboxed app's Open and Save panels
    /// are drawn by a panel process: the app's own window for the panel carries its elements, and
    /// the panel process's window, at the frame those elements report, carries its pixels.
    private func captureWindow(for window: Window, deadline: Deadline) async throws(EngineError) -> Window {
        let owners = panelProcesses(window.pid)
        guard !owners.isEmpty else { return window }
        let read = try await callTool(
            "get_window_state",
            [
                "pid": .number(Double(window.pid)), "window_id": .number(Double(window.number)),
                "tree_format": .string("elements"), "include_screenshot": .bool(false), "max_elements": .number(1),
            ], deadline)
        guard let rootFrame = ElementRecords.frame(read["structuredContent"]?["elements"]?.arrayValue?.first?["frame"]),
            let frame = window.frame, !Self.sameSize(rootFrame, frame)
        else { return window }
        let all = Self.listings(try await callTool("list_windows", [:], deadline))
        return Self.panelWindow(for: window, frame: rootFrame, owners: owners, in: all)
    }

    static func panelWindow(for window: Window, frame: Rect, owners: Set<Int32>, in listings: [WindowListing]) -> Window
    {
        let matches = listings.filter {
            owners.contains($0.window.pid) && $0.window.title == window.title
                && $0.window.frame.map { Self.sameSize($0, frame) } == true
        }
        return matches.count == 1 ? matches[0].window : window
    }

    private static func sameSize(_ a: Rect, _ b: Rect) -> Bool {
        abs(a.x - b.x) < 2 && abs(a.y - b.y) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
    }

    /// One input in the background, to the app where it is. No foreground delivery exists: the
    /// engine's `bring_to_front` is called only to give the person's own window its keyboard back.
    public func perform(
        _ input: EngineInput, to destination: Destination, nameTag: String, deadline: Deadline,
        connected: @escaping @Sendable () -> Bool
    ) async throws(EngineError) {
        var pixels = destination.window
        let capture = input.isPixel ? pixels.flatMap { captures[nameTag]?[$0] } : nil
        if let window = pixels, let capture {
            guard capture.contains(input) else { throw .refused(.outsideScreenshot(capture.width, capture.height)) }
            if capture.window != window, try await captureWindow(for: window, deadline: deadline) != capture.window {
                throw .refused(.notReachable)
            }
            pixels = capture.window
        }
        var (tool, arguments) = EngineInputs.call(for: input, to: destination, pixels: pixels)
        if EngineInputs.skipsWindowReport(input) {
            // The host waits for AX quiet and follows newly opened windows. The detached
            // observation still protects against an app stealing foreground focus.
            arguments["post_action_wait"] = .string("none")
        } else if case .clickElement(_, let click) = input,
            click.button == .left, click.count == 1, click.modifiers.isEmpty
        {
            // Keep delivery and effect checks, but let the host's settled read
            // observe window changes when the press has no suspected no-op.
            arguments["post_action_wait"] = .string("verify")
        }
        _ = try await callTool(
            tool, arguments.merging(["session": .string(nameTag)]) { ours, _ in ours }, deadline,
            mutationPID: destination.pid, connected: connected, pixelCapture: capture)
    }

    /// The person's window key again. For a window that is already in front this makes it key
    /// without raising the app's other windows, which is how a keyboard taken by a hidden panel
    /// comes back.
    public func giveKeyboardBack(to pid: Int32, window: Int?, deadline: Deadline) async throws(EngineError) {
        var arguments: [String: JSONValue] = ["pid": .number(Double(pid))]
        if let window { arguments["window_id"] = .number(Double(window)) }
        _ = try await callTool("bring_to_front", arguments, deadline)
    }

    public func startCursor(nameTag: String, deadline: Deadline) async throws(EngineError) {
        _ = try await callTool(
            "start_session",
            [
                "session": .string(nameTag),
                "cursor_theme": .object(["theme_id": .string("frontdesk.pointer")]),
                "cursor_motion": .object([
                    "style": .string("spring_settle"), "timing": .string("fixed"),
                    // A brief compression at the hotspot distinguishes a press from a move.
                    "effects": .object(["squish": .string("on")]),
                    "glide_duration_ms": .number(Timing.cursorGlide.timeInterval * 1000),
                    // Sessions ends the cursor when it releases the last app.
                    "idle_hide_ms": .number(0),
                ]),
                "cursor_badge": .object(["show_session_label": .bool(true)]),
            ], deadline)
        if Log.timingEnabled { Log.timing.info("Presence cursor started") }
    }

    public func endCursor(nameTag: String) async {
        captures[nameTag] = nil
        do {
            _ = try await callTool("end_session", ["session": .string(nameTag)], Deadline(fromNow: Timing.engineCall))
            if Log.timingEnabled { Log.timing.info("Presence cursor retired") }
        } catch {
            Log.engine.error("Could not end an agent cursor: \(String(describing: error), privacy: .public)")
        }
    }
}
