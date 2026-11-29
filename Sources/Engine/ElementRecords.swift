// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Wire

/// Turns a `get_window_state` reply into one tree of Core elements. The engine sends actionable rows
/// (`elements`) and display-only rows (`observations`) in two arrays; `tree_order` interleaves them
/// and `parent_key` nests them. Every row's `element_key` names the same accessibility element across
/// reads of one engine process, whose `engine_instance` is the lineage.
enum ElementRecords {
    static func read(_ structured: JSONValue, window: Window) -> WindowRead {
        let rows = ((structured["elements"]?.arrayValue ?? []) + (structured["observations"]?.arrayValue ?? []))
            .sorted { ($0["tree_order"]?.numberValue ?? .infinity) < ($1["tree_order"]?.numberValue ?? .infinity) }
        // Without keys there is no identity across reads: every read is its own lineage, so its
        // elements all get new IDs and old IDs answer `element_gone`.
        let snapshot = structured["snapshot_id"]?.stringValue ?? "unknown"
        let lineage = structured["engine_instance"]?.stringValue ?? "snapshot:\(snapshot):\(window.number)"
        var children: [String: [Int]] = [:]
        var roots: [Int] = []
        let keys = rows.map { $0["element_key"]?.stringValue }
        let known = Set(keys.compactMap { $0 })
        for (index, row) in rows.enumerated() {
            if let parent = row["parent_key"]?.stringValue, known.contains(parent) {
                children[parent, default: []].append(index)
            } else {
                roots.append(index)
            }
        }
        func build(_ index: Int) -> Element {
            var element = self.element(rows[index], lineage: lineage)
            if let key = keys[index] { element.children = (children[key] ?? []).map(build) }
            return element
        }
        // The menu bar is reached with `menu`, not printed with every window.
        let built = roots.map(build).filter { $0.role != "AXMenuBar" }
        // The scoped AX root describes the current tab. The window server's title can lag a tab
        // change or be absent when Screen Recording is off.
        let title =
            built.first { $0.role == "AXWindow" }?.title.flatMap { $0.isEmpty ? nil : $0 }
            ?? structured["window_title"]?.stringValue ?? window.title
        return WindowRead(
            window: Window(pid: window.pid, number: window.number, title: title, frame: window.frame),
            appName: structured["app_name"]?.stringValue ?? "Unknown", roots: built, lineage: lineage,
            complete: structured["truncated"]?.boolValue != true
                && !rows.contains { ($0["omitted_children"]?.numberValue ?? .zero) > 0 })
    }

    static func element(_ row: JSONValue, lineage: String) -> Element {
        let customActions = (row["custom_actions"]?.arrayValue ?? []).compactMap { $0["name"]?.stringValue }
        return Element(
            role: row["role"]?.stringValue ?? "AXUnknown",
            identity: row["element_key"]?.stringValue.map { ElementIdentity("\(lineage)/\($0)") },
            locator: row["element_token"]?.stringValue.map(ElementLocator.init),
            subrole: row["subrole"]?.stringValue,
            roleDescription: row["role_description"]?.stringValue,
            title: row["title"]?.stringValue,
            description: row["description"]?.stringValue,
            value: row["value"]?.stringValue,
            valueDescription: row["value_description"]?.stringValue,
            help: row["help"]?.stringValue,
            placeholder: row["placeholder"]?.stringValue,
            identifier: row["identifier"]?.stringValue,
            url: row["url"]?.stringValue,
            settable: row["settable"]?.boolValue,
            enabled: row["enabled"]?.boolValue,
            selected: row["selected"]?.boolValue,
            expanded: row["expanded"]?.boolValue,
            focused: row["focused"]?.boolValue == true,
            actions: (row["actions"]?.arrayValue ?? []).compactMap(\.stringValue) + customActions,
            frame: frame(row["frame"]),
            omittedChildren: row["omitted_children"]?.numberValue.flatMap(Int.init(exactly:)) ?? .zero)
    }

    static func frame(_ value: JSONValue?) -> Rect? {
        guard let value, let x = value["x"]?.numberValue, let y = value["y"]?.numberValue,
            let width = value["w"]?.numberValue ?? value["width"]?.numberValue,
            let height = value["h"]?.numberValue ?? value["height"]?.numberValue
        else { return nil }
        return Rect(x: x, y: y, width: width, height: height)
    }
}
