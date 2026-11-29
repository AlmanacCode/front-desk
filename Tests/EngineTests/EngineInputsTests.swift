// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Testing
import Wire

@testable import Engine

struct EngineInputsTests {
    private let window = Window(pid: 7, number: 70, title: "Notes")
    private let panel = Window(pid: 9, number: 90, title: "Open")

    @Test func panelPixelsRequireOneMatchingWindowOfAnOwnedPanelProcess() {
        let frame = Rect(x: 20, y: 30, width: 400, height: 250)
        let panel = Window(pid: 9, number: 90, title: window.title, frame: frame)
        let other = Window(pid: 10, number: 91, title: window.title, frame: frame)
        let listings = [other, panel].map { WindowListing(window: $0, zIndex: nil, onScreen: true) }
        #expect(CuaDriverEngine.panelWindow(for: window, frame: frame, owners: [], in: listings) == window)
        #expect(CuaDriverEngine.panelWindow(for: window, frame: frame, owners: [9], in: listings) == panel)
        #expect(CuaDriverEngine.panelWindow(for: window, frame: frame, owners: [9, 10], in: listings) == window)
    }

    private func call(_ input: EngineInput, pixels: Window? = nil) -> (String, [String: JSONValue]) {
        EngineInputs.call(for: input, to: .window(window), pixels: pixels ?? window)
    }

    @Test func dragsBudgetTravelForTheDistance() {
        let start = ScreenshotPoint(x: 0, y: 0)
        for (distance, time) in [(120.0, 120.0), (600.0, 300.0), (2000.0, 500.0)] {
            let (_, arguments) = call(.drag(from: start, to: ScreenshotPoint(x: 0, y: distance)))
            #expect(arguments["duration_ms"] == .number(time))
        }
    }

    @Test func dragSuccessRequiresConfirmationFromTheReceiver() {
        let posted = JSONValue.object([
            "structuredContent": .object(["effect": .string("unverifiable"), "verified": .bool(false)])
        ])
        #expect(EngineRefusals.failure(in: posted, tool: "drag") == .effectUnverified)
        #expect(EngineRefusals.failure(in: .object([:]), tool: "drag") == .effectUnverified)
        let confirmed = JSONValue.object(["structuredContent": .object(["effect": .string("confirmed")])])
        #expect(EngineRefusals.failure(in: confirmed, tool: "drag") == nil)
        let incomplete = JSONValue.object([
            "isError": .bool(true),
            "structuredContent": .object(["effect": .string("no_drop"), "code": .string("background_unavailable")]),
        ])
        #expect(EngineRefusals.failure(in: incomplete, tool: "drag") == .deliveryUnconfirmed)
    }

    @Test func aFailedPressNamesOneWindowForIndependentVerification() {
        func reply(_ windows: [JSONValue]) -> JSONValue {
            .object([
                "structuredContent": .object([
                    "effect": .string("unverifiable"), "press_returned_error": .bool(true),
                    "new_windows": .array(windows),
                ])
            ])
        }
        let window: JSONValue = .object(["pid": .number(7), "window_id": .number(72)])
        let valid = reply([window])
        #expect(EngineRefusals.failure(in: valid, tool: "click") == .verifyOpenedWindow(pid: 7, number: 72))
        #expect(EngineRefusals.failure(in: valid, tool: "click", explicitAction: true) == .deliveryUnconfirmed)
        #expect(EngineRefusals.failure(in: valid, tool: "click", pointClick: true) == .deliveryUnconfirmed)
        for reply in [
            reply([]), reply([window, window]), reply([.object(["pid": .number(7), "window_id": .number(-1)])]),
        ] {
            #expect(EngineRefusals.failure(in: reply, tool: "click") == .deliveryUnconfirmed)
        }
    }

    @Test func missingScreenshotContextIsAPreDispatchRefusal() {
        let result: JSONValue = .object([
            "isError": .bool(true),
            "structuredContent": .object(["code": .string("screenshot_context_missing")]),
        ])
        let problem = EngineRefusals.failure(in: result, tool: "click", pointClick: true)?.problem
        #expect(problem?.type == .screenshotContextMissing)
        #expect(problem?.effect == Problem.Effect.none)
        #expect(problem?.detail.contains("Take a new screenshot") == true)
    }

    @Test func anAppWithNoWindowIsNamedByItsPidAloneForItsMenuBar() {
        let new = EngineInputs.call(for: .menu(["File", "New"]), to: .app(7), pixels: nil)
        #expect(new.0 == "invoke_menu")
        #expect(new.1["pid"] == .number(7))
        #expect(new.1["window_id"] == nil)
        let shortcut = EngineInputs.call(
            for: .key(KeyChord(modifiers: [.command], key: .character("n"))), to: .app(7), pixels: nil)
        #expect(shortcut.0 == "hotkey")
        #expect(shortcut.1["window_id"] == nil)
        #expect(EngineInputs.target(.app(7)) == ["pid": .number(7)])
        // Only a menu item, or the combination that runs one, reaches an app without a window.
        #expect(EngineInput.menu(["File", "New"]).reachesAppWithoutWindow)
        #expect(EngineInput.key(KeyChord(modifiers: [.command], key: .character("n"))).reachesAppWithoutWindow)
        #expect(!EngineInput.key(KeyChord(key: .named(.return))).reachesAppWithoutWindow)
        #expect(!EngineInput.type("hello").reachesAppWithoutWindow)
    }

    @Test func keysWithModifiersGoAsCombinationsSoMenuShortcutsWork() {
        let save = call(.key(KeyChord(modifiers: [.command], key: .character("s"))))
        #expect(save.0 == "hotkey")
        #expect(save.1["keys"] == .array([.string("cmd"), .string("s")]))
        let enter = call(.key(KeyChord(key: .named(.return))))
        #expect(enter.0 == "press_key")
        #expect(enter.1["key"] == .string("return"))
        #expect(call(.key(KeyChord(key: .named(.pageDown)))).1["key"] == .string("pagedown"))
        #expect(call(.key(KeyChord(key: .named(.forwardDelete)))).1["key"] == .string("forward_delete"))
        let shifted = call(.key(KeyChord(modifiers: [.shift, .control], key: .named(.tab))))
        #expect(shifted.1["keys"] == .array([.string("ctrl"), .string("shift"), .string("tab")]))
    }

    @Test func elementClicksPickTheirTool() {
        let locator = ElementLocator("s1:4")
        #expect(call(.clickElement(locator, Click())).0 == "click")
        #expect(call(.clickElement(locator, Click(button: .right))).0 == "right_click")
        #expect(call(.clickElement(locator, Click(count: 2))).0 == "double_click")
        let modified = call(.clickElement(locator, Click(modifiers: [.command])))
        #expect(modified.1["modifier"] == .array([.string("cmd")]))
        #expect(EngineInput.clickElement(locator, Click(modifiers: [.command])).needsFront)
        #expect(!EngineInput.clickElement(locator, Click()).needsFront)
        #expect(call(.press(locator, action: "AXCancel")).1["action"] == .string("cancel"))
        #expect(call(.press(locator, action: "AXRaise")).1["action"] == .string("AXRaise"))
    }

    @Test func valueWritesLeaveTheWindowReportToTheHostWhileClicksKeepTheirEffectChecks() {
        let locator = ElementLocator("s1:4")
        #expect(EngineInputs.skipsWindowReport(.setValue(locator, "exact text")))
        #expect(!EngineInputs.skipsWindowReport(.clickElement(locator, Click())))
    }

    @Test func pixelInputGoesToTheWindowTheScreenshotShowed() {
        let click = call(.clickPoint(ScreenshotPoint(x: 5, y: 6), Click()), pixels: panel)
        #expect(click.1["pid"] == .number(9))
        #expect(click.1["window_id"] == .number(90))
        let typed = call(.type("hi"), pixels: panel)
        #expect(typed.1["pid"] == .number(7))
    }

    @Test func selectAndScroll() {
        let select = call(.select(ElementLocator("s1:2"), text: "milk", Selection(placement: .before, suffix: ",")))
        #expect(select.0 == "select_text")
        #expect(select.1["cursor"] == .string("before"))
        #expect(select.1["suffix"] == .string(","))
        let scroll = call(.scroll(.element(ElementLocator("s1:3")), .down, pages: 2))
        #expect(scroll.1["amount"] == .number(Double(2 * Limits.scrollNotchesPerPage)))
    }

    @Test func typedTextAlreadyDispatchedDoesNotRequestAForegroundRetry() {
        let result = JSONValue.object([
            "isError": .bool(true),
            "structuredContent": .object([
                "code": .string("type_text_incomplete"),
                "effect": .string("partial"),
                "escalation": .object(["recommended": .string("foreground")]),
            ]),
        ])
        #expect(EngineRefusals.failure(in: result) == .deliveryUnconfirmed)
    }

    @Test func aPostedTypeWithoutReadbackAndAnOpaqueClickFailureAreUncertain() {
        let posted = JSONValue.object(["structuredContent": .object(["effect": .string("unverifiable")])])
        #expect(EngineRefusals.failure(in: posted, tool: "type_text") == .effectUnverified)
        #expect(EngineRefusals.failure(in: posted, tool: "invoke_menu") == nil)
        let failure = JSONValue.object([
            "isError": .bool(true), "structuredContent": .object(["code": .string("tool_invocation_failed")]),
        ])
        #expect(EngineRefusals.failure(in: failure, tool: "click") == .deliveryUnconfirmed)
    }

    /// "Nothing ran" must be true: an engine report that failed after the input ran is a delivered
    /// input, a suspected no-op is a delivered input, and only a pid-only input refused for want of a
    /// window sent nothing.
    @Test func onlyAnInputThatWasNotSentReadsAsNothingRan() {
        let mismatch = JSONValue.object([
            "isError": .bool(true),
            "structuredContent": .object([
                "code": .string("action_outcome_mismatch"), "execution_state": .string("unknown"),
            ]),
        ])
        #expect(EngineRefusals.failure(in: mismatch, tool: "invoke_menu") == .effectUnverified)
        let windowless = JSONValue.object([
            "isError": .bool(true),
            "structuredContent": .object(["code": .string("window_target_not_found"), "effect": .string("refused")]),
        ])
        #expect(EngineRefusals.failure(in: windowless, tool: "hotkey") == .refused(.windowRequired))
        let noop = JSONValue.object(["structuredContent": .object(["effect": .string("suspected_noop")])])
        #expect(EngineRefusals.failure(in: noop, tool: "click", explicitAction: true) == .effectUnverified)
        #expect(EngineRefusals.failure(in: noop, tool: "press_key") == .effectUnverified)
        let failedNoop = JSONValue.object([
            "isError": .bool(true), "structuredContent": .object(["effect": .string("suspected_noop")]),
        ])
        #expect(EngineRefusals.failure(in: failedNoop, tool: "click") == .deliveryUnconfirmed)
    }

    @Test func pointClickNeedsReceiverEvidenceToSucceed() {
        let posted = JSONValue.object(["structuredContent": .object(["effect": .string("unverifiable")])])
        #expect(EngineRefusals.failure(in: posted, tool: "click", pointClick: true) == .effectUnverified)
        #expect(EngineRefusals.failure(in: posted, tool: "click") == .effectUnverified)
        #expect(EngineRefusals.failure(in: .object([:]), tool: "click", pointClick: true) == .effectUnverified)
        let confirmed = JSONValue.object(["structuredContent": .object(["effect": .string("confirmed")])])
        #expect(EngineRefusals.failure(in: confirmed, tool: "click", pointClick: true) == nil)
    }

    @Test func refusalsAreClassifiedByCode() {
        let gone = JSONValue.object(["error": .object(["code": .string("stale_element_token")])])
        #expect(EngineRefusals.classify(gone) == .elementGone)
        let menu = JSONValue.object(["refusal": .object(["code": .string("menu_path_unavailable")])])
        #expect(EngineRefusals.classify(menu) == .menuUnavailable)
        let ambiguous = JSONValue.object(["code": .string("text_ambiguous"), "matches": .number(3)])
        #expect(EngineRefusals.classify(ambiguous) == .textAmbiguous(count: 3))
        // Only a refusal that advises the front is sent again there; without the advice (a window on
        // another Space), bringing it forward would move the user's screen.
        let advised = JSONValue.object([
            "code": .string("window_not_key"), "effect": .string("refused"),
            "escalation": .object(["recommended": .string("foreground")]),
        ])
        #expect(EngineRefusals.classify(advised) == .needsForeground)
        #expect(EngineRefusals.classify(.object(["code": .string("window_not_key")])) == .notReachable)
        let disabled = JSONValue.object([
            "code": .string("element_disabled"), "escalation": .object(["recommended": .string("foreground")]),
        ])
        #expect(EngineRefusals.classify(disabled) == .needsForeground)
        // `key super+w` to a document in the background: File > Close is disabled there, and the
        // shortcut sent as keys did nothing but beep. It is sent again in front.
        #expect(EngineRefusals.classify(.object(["code": .string("background_unavailable")])) == .needsForeground)
        // `key super+s` to a TextEdit document already autosaved to iCloud Drive: the engine's
        // background save needs Automation consent, which the host never asks for, so the agent got
        // `internal_error`. In front, the menu works and opens the Save sheet.
        let consent = JSONValue.object([
            "status": .string("refused"), "refusal": .object(["code": .string("automation_consent_required")]),
        ])
        #expect(EngineRefusals.classify(consent) == .needsForeground)
        // A click on an element under a sheet: covered, not gone.
        let covered = JSONValue.object(["refusal": .object(["code": .string("element_covered_by_sheet")])])
        #expect(EngineRefusals.classify(covered) == .elementCovered)
        #expect(EngineRefusals.classify(.object(["code": .string("odd")])) == .other(code: "odd"))
    }

    /// A paste in the background is an Accessibility insert into the window, never keys or the
    /// clipboard; a panel another process draws, or a field that takes no insert, goes to the front.
    @Test func anInsertAsksForTheAccessibilityInsertOnly() {
        let insert = call(.insert("a \"b\"\n"))
        #expect(insert.0 == "type_text")
        #expect(insert.1["insert_only"] == .bool(true))
        #expect(insert.1["text"] == .string("a \"b\"\n"))
        #expect(insert.1["window_id"] == .number(70))
        #expect(EngineRefusals.classify(.object(["code": .string("remote_panel")])) == .needsForeground)
        #expect(EngineRefusals.classify(.object(["code": .string("ax_insert_unavailable")])) == .needsForeground)
    }

}
