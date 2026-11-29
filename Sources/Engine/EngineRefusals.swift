// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Wire

/// cua-driver's refusal codes, each mapped once to the reason the rest of the host works with. The
/// code sits in `error.code` (action results), `refusal.code`, or `code`; the message text beside it
/// is for people and is never read.
enum EngineRefusals {
    static func failure(
        in result: JSONValue, tool: String = "", pointClick: Bool = false, explicitAction: Bool = false
    ) -> EngineError? {
        let structured = result["structuredContent"]
        let effect = structured?["effect"]?.stringValue
        let failed = result["isError"]?.boolValue == true
        if structured?["press_returned_error"]?.boolValue == true {
            guard !failed, effect == "unverifiable", tool == "click", !pointClick, !explicitAction,
                let windows = structured?["new_windows"]?.arrayValue, windows.count == 1,
                let pid = windows[0]["pid"]?.numberValue.flatMap(Int32.init(exactly:)), pid > 0,
                let number = windows[0]["window_id"]?.numberValue.flatMap(UInt32.init(exactly:)), number > 0
            else { return .deliveryUnconfirmed }
            return .verifyOpenedWindow(pid: pid, number: Int(number))
        }
        // This pre-dispatch refusal also comes from older point tools that omit the effect field.
        let refusal = classify(structured)
        if refusal == .screenshotContextMissing || refusal == .screenshotStale { return .refused(refusal) }
        switch effect {
        case "no_drop" where tool == "drag":
            return .deliveryUnconfirmed
        case "partial", "unknown":
            return .deliveryUnconfirmed
        case "suspected_noop" where !failed:
            // Delivered, and the engine saw nothing change: many inputs change nothing visible (an
            // operator key, Raise, Scroll To Visible). The call says so beside the state.
            return .effectUnverified
        case "suspected_noop":
            return .deliveryUnconfirmed
        case "unverifiable" where failed:
            return .deliveryUnconfirmed
        default:
            // The input ran and only the engine's report of it failed (its result did not fit its
            // own record): "the tool may have executed". A windowless File > New lands here while
            // it opens the window. Never "nothing ran"; the call reads what happened.
            if failed, structured?["execution_state"]?.stringValue == "unknown" {
                return .effectUnverified
            }
            guard failed || effect == "refused" || structured?["status"]?.stringValue == "refused" else {
                if effect != "confirmed",
                    pointClick || tool == "drag" || !explicitAction && checksEffect(tool) && effect == "unverifiable"
                {
                    return .effectUnverified
                }
                return nil
            }
            if code(structured) == "tool_invocation_failed",
                ["click", "double_click", "right_click", "type_text"].contains(tool)
            {
                return .deliveryUnconfirmed
            }
            return .refused(refusal)
        }
    }

    private static func checksEffect(_ tool: String) -> Bool {
        ["click", "right_click", "double_click", "type_text"].contains(tool)
    }

    static func code(_ structured: JSONValue?) -> String? {
        structured?["error"]?["code"]?.stringValue ?? structured?["refusal"]?["code"]?.stringValue
            ?? structured?["code"]?.stringValue
    }

    static func classify(_ structured: JSONValue?) -> EngineError.Refusal {
        guard let code = code(structured) else { return .other(code: "none") }
        switch code {
        case "stale_element_token", "element_outside_target_window", "element_not_found", "element_unavailable":
            return .elementGone
        case "element_covered_by_sheet":
            return .elementCovered
        case "write_not_applied", "not_settable", "value_not_settable", "attribute_not_settable":
            return .notSettable
        case "window_id_not_found", "px_window_not_found", "window_not_found":
            return .windowGone
        case "window_target_not_found":
            // An input that needs a window, to an app with none open: nothing was sent.
            return .windowRequired
        case "ax_window_unresolved", "off_space_or_ax_unresolved":
            return .notReachable
        case "pid_not_found", "process_not_found", "app_not_running":
            return .appGone
        case "app_not_found", "LAUNCH_FAILED":
            return .appNotFound
        case "menu_path_unavailable":
            return .menuUnavailable
        case "text_not_found", "no_text_value":
            return .textNotFound
        case "text_ambiguous":
            let matches = structured?["matches"]
            let count = matches?.numberValue.map(Int.init) ?? matches?.arrayValue?.count ?? 2
            return .textAmbiguous(count: count)
        case "screenshot_context_missing":
            return .screenshotContextMissing
        case "screenshot_context_stale":
            return .screenshotStale
        case "screen_recording_not_granted", "direct_capture_consent_required":
            return .screenAccessOff
        case "accessibility_not_granted", "permission_required":
            return .permissionMissing
        case "screen_locked":
            return .screenLocked
        case "session_ended":
            return .sessionEnded
        case "automation_consent_required":
            // A Save macOS keeps disabled in the background, of a document that already has a file
            // (TextEdit autosaves a new document into iCloud Drive): the engine would save it through
            // the app's scripting, which needs a permission the host never asks for. Only the front
            // takes it: `needs_front`.
            return .needsForeground
        case "remote_panel", "ax_insert_unavailable":
            // A panel another process draws (a sandboxed app's Save panel) would take the person's
            // keyboard if its window were made key in the background; a field that takes no
            // Accessibility insert takes text only as keys. Neither is sent as it is.
            return .needsForeground
        case "minimized_or_hidden":
            // Shown again it would take the input, but showing a hidden app or a minimised window
            // changes the person's screen: never done for an agent.
            return .notShown
        case "background_unavailable":
            // A menu item, or the shortcut that runs it, that macOS keeps disabled while the app is
            // behind the user's window: only the front takes it, which Front Desk never uses.
            return .needsForeground
        case "window_not_key", "target_focus_unconfirmed", "foreground_unavailable",
            "target_occluded", "select_menu_would_raise_window", "element_disabled":
            return advisesForeground(structured) ? .needsForeground : .notReachable
        default:
            return advisesForeground(structured) ? .needsForeground : .other(code: code)
        }
    }

    /// The refusal as the rest of the host should hear it, given whether the process it names still
    /// runs. The child reports the windows and elements of an app that quit or crashed as missing,
    /// which would read as "the app has no window open" and send an agent to File > New in a
    /// process that is gone. Only refusals that say nothing ran change: an uncertain delivery stays
    /// uncertain, and a Stop, a locked screen or a switch turned off say more than the app's exit.
    static func forProcess(_ refusal: EngineError.Refusal, running: Bool) -> EngineError.Refusal {
        guard !running else { return refusal }
        switch refusal {
        case .elementGone, .elementCovered, .notSettable, .windowGone, .windowRequired, .menuUnavailable,
            .textNotFound, .textAmbiguous, .needsForeground, .notReachable, .notShown:
            return .appGone
        case .appGone, .appNotFound, .screenAccessOff, .permissionMissing, .screenLocked, .sessionEnded,
            .screenshotContextMissing, .screenshotStale, .screenshotTitleRedacted, .other:
            return refusal
        }
    }

    /// Whether the refusal says the same input would work with the app in front. It leaves the advice
    /// out where bringing the app forward would not help, or would switch the user's Space.
    static func advisesForeground(_ structured: JSONValue?) -> Bool {
        structured?["escalation"]?["recommended"]?.stringValue == "foreground"
            || structured?["escalation"]?["target"]?.stringValue == "foreground"
    }
}
