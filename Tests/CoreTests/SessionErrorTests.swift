// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Testing
import Wire

/// The details are public API: agents are taught to act on these exact sentences.
struct SessionErrorTests {
    @Test func stopTellsTheAgentToEndItsTask() {
        let problem = SessionError.stopped.problem
        #expect(problem.type == .userStopped)
        #expect(problem.exitStatus == 81)
        #expect(
            problem.detail
                == "The user stopped you, so your command did not run. Stop, tell them what you finished, "
                + "and say you can continue when they ask.")
    }

    @Test func theUserActingIsWorthRunningAgain() {
        let problem = SessionError.userActing(app: "Slack", typing: true).problem
        #expect(problem.type == .userActing)
        #expect(problem.exitStatus == 75)
        #expect(
            problem.detail
                == "The user is typing in Slack, so your command did not run. Run it again, and don't end your turn.")
        #expect(
            SessionError.userActing(app: "Slack", typing: false).problem.detail.hasPrefix("The user is using Slack,"))
    }

    @Test func aChangedAppAsksTheAgentToDecideAgain() {
        let byUser = SessionError.appChanged(app: "Slack", why: .byPerson).problem
        #expect(byUser.type == .appChanged)
        #expect(byUser.exitStatus == 80)
        #expect(
            byUser.detail
                == "The user changed Slack since your last output, so your command did not run. The current state is "
                + "below; decide your next step from it.")
        #expect(byUser.context["reason"] == .string("user"))
        #expect(
            SessionError.appChanged(app: "Slack", why: .unseen).problem.detail.hasPrefix(
                "Slack may have changed since your last output"))
    }

    /// Each clash says what changed and the one next step, and names the element for code.
    @Test func aClashSaysWhatChangedAndKeepsThePersonsText() {
        let draft = SessionError.appChanged(app: "Slack", why: .draft(ElementID(31))).problem
        #expect(
            draft.detail
                == "The user typed in element 31 in Slack since your last output, so your command did not run and "
                + "their text is kept. The current state is below; ask them before you change it.")
        #expect(draft.context["reason"] == .string("draft"))
        #expect(draft.context["element"] == .number(31))
        let focus = SessionError.appChanged(app: "Slack", why: .focusMoved(byPerson: true)).problem
        #expect(focus.detail.hasPrefix("The user moved the keyboard focus in Slack since your last output"))
        #expect(focus.detail.hasSuffix("click the field you mean first."))
        let point = SessionError.appChanged(app: "Maps", why: .windowMoved).problem
        #expect(point.detail.hasSuffix("Use an element ID, or take a new screenshot."))
        let page = SessionError.appChanged(app: "Chrome", why: .navigated(byPerson: false)).problem
        #expect(page.detail.hasPrefix("Chrome went to another page or document in Chrome since your last output"))
    }

    @Test func aWindowInUseNamesTheOtherAgent() {
        let problem = SessionError.windowInUse(app: "Slack", holder: "Codex 2", window: "Compose").problem
        #expect(problem.type == .windowInUse)
        #expect(problem.exitStatus == 80)
        #expect(
            problem.detail
                == "Codex 2 is using the window “Compose” in Slack, so your command did not run. Choose another window."
        )
    }

    @Test func aLockedScreenPausesDesktopWork() {
        let locked = SessionError.screenUnavailable(.locked).problem
        #expect(locked.type == .screenLocked)
        #expect(locked.exitStatus == 69)
        #expect(locked.detail == "The Mac is locked, so nothing ran. Leave desktop work paused until it is unlocked.")
        #expect(SessionError.screenUnavailable(.otherUser).problem.detail.hasPrefix("Another user is using"))
    }

    @Test func secureInputBlocksTypingAndNamesTheHolder() {
        let problem = InputError.blocked(holder: "1Password", line: 2).problem
        #expect(problem.type == .inputBlocked)
        #expect(problem.exitStatus == 77)
        #expect(
            problem.detail
                == "Secure input is on (macOS reports 1Password). Line 2 sent no keys or text. "
                + "Reading and non-text actions remain available. Leave text entry blocked while secure input is on."
        )
        #expect(
            InputError.blocked(holder: nil, line: nil).problem.detail.hasPrefix(
                "Secure input is on. Your command sent no keys or text."))
    }

    @Test func theMacStateGatesActionsAndTyping() throws {
        let locked = MacState(screen: .locked, secureInput: .off)
        #expect(throws: SessionError.screenUnavailable(.locked)) { try locked.checkScreen() }
        try locked.checkTyping()
        let secure = MacState(screen: .unlocked, secureInput: .on(holder: "Terminal"))
        try secure.checkScreen()
        #expect(throws: InputError.blocked(holder: "Terminal", line: 3)) { try secure.checkTyping(line: 3) }
    }
}
