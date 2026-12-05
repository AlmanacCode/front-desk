// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

struct SessionKeyTests {
    @Test func t3CodesThreadWinsOverTheAgentsOwn() {
        let environment = ["T3CODE_THREAD_ID": "t", "CODEX_THREAD_ID": "c", "CLAUDE_CODE_SESSION_ID": "s"]
        #expect(SessionKey.fromEnvironment(environment, allowOverride: false) == SessionKey("t3:t"))
    }

    @Test func eachAgentsVariableHasItsOwnNamespace() {
        #expect(SessionKey.fromEnvironment(["CODEX_THREAD_ID": "x"], allowOverride: false) == SessionKey("codex:x"))
        #expect(
            SessionKey.fromEnvironment(["CLAUDE_CODE_SESSION_ID": "x"], allowOverride: false) == SessionKey("claude:x"))
        #expect(
            SessionKey.fromEnvironment(["ANTIGRAVITY_CONVERSATION_ID": "x"], allowOverride: false)
                == SessionKey("antigravity:x"))
    }

    @Test func aShellThatNamesNoConversationSendsNoKey() {
        #expect(SessionKey.fromEnvironment(["GEMINI_CLI": "1"], allowOverride: false) == nil)
        #expect(SessionKey.fromEnvironment(["CODEX_THREAD_ID": ""], allowOverride: false) == nil)
    }

    @Test func theOverrideWorksOnlyWhereAllowed() {
        let environment = ["COMPUTER_SESSION": "test", "CODEX_THREAD_ID": "x"]
        #expect(SessionKey.fromEnvironment(environment, allowOverride: true) == SessionKey("debug:test"))
        #expect(SessionKey.fromEnvironment(environment, allowOverride: false) == SessionKey("codex:x"))
    }

    @Test func theShellComesFromTheEnvironment() {
        #expect(AgentShell(environment: ["CODEX_THREAD_ID": "t"]) == .codex)
        #expect(AgentShell(environment: ["CODEX_THREAD_ID": "t", "T3CODE_THREAD_ID": "x"]) == .codex)
        #expect(AgentShell(environment: ["CLAUDE_CODE_SESSION_ID": "s"]) == .claudeCode)
        #expect(AgentShell(environment: ["CLAUDECODE": "1"]) == .claudeCode)
        #expect(AgentShell(environment: ["CLAUDE_AGENT_SDK_VERSION": "0.3.0"]) == .claudeCode)
        #expect(
            AgentShell(environment: ["ANTIGRAVITY_AGENT": "1", "CLAUDE_AGENT_SDK_VERSION": "0.3.0"]) == .antigravity)
        #expect(AgentShell(environment: ["ANTIGRAVITY_CONVERSATION_ID": "c", "T3CODE_THREAD_ID": "x"]) == .antigravity)
        #expect(AgentShell(environment: ["T3CODE_THREAD_ID": "x"]) == .other)
    }
}
