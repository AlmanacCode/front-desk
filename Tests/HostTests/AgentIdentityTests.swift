// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Darwin
import Testing
import Wire

@testable import Host

struct AgentIdentityTests {
    private func process(_ pid: Int32, _ name: String, _ known: String? = nil) -> AgentIdentity.Ancestor {
        AgentIdentity.Ancestor(
            process: ProcessIdentity(pid: pid, startMicroseconds: Int64(pid) * 10),
            executableName: name,
            known: known.flatMap { wanted in KnownAgent.all.first { $0.name == wanted } })
    }

    @Test func claudeCodeInsideT3CodeIsClaudeCode() throws {
        // As read on this Mac: computer ← zsh ← claude ← T3 Code's server ← T3 Code.
        let agent = try #require(
            AgentIdentity.resolve([
                process(5, "computer"), process(4, "zsh"), process(3, "2.1.327", "Claude Code"),
                process(2, "T3 Code (Nightly)", "T3 Code"), process(1, "T3 Code (Nightly)", "T3 Code"),
            ]))
        #expect(agent.name == "Claude Code")
        #expect(agent.process.pid == 3)
    }

    @Test func aScriptTheAgentRunsStaysBoundToTheAgent() throws {
        let agent = try #require(
            AgentIdentity.resolve([
                process(6, "computer"), process(5, "python3"), process(4, "timeout"), process(3, "zsh"),
                process(2, "codex", "Codex"),
            ]))
        #expect(agent.name == "Codex")
        #expect(agent.process.pid == 2)
    }

    @Test func geminiOnNodeIsAnUnknownProgramEvenInATerminal() throws {
        // node is signed by the Node.js Foundation, not by Google, so it cannot be named.
        let agent = try #require(
            AgentIdentity.resolve([
                process(6, "computer"), process(5, "bash"), process(4, "node"), process(3, "zsh"), process(2, "login"),
                process(1, "Terminal", "Terminal"),
            ]))
        #expect(agent.name == "Unknown program (node)")
        #expect(agent.process.pid == 4)
    }

    @Test func theUserTypingInATerminalIsNamedByTheTerminal() throws {
        let agent = try #require(
            AgentIdentity.resolve([
                process(4, "computer"), process(3, "zsh"), process(2, "login"), process(1, "Terminal", "Terminal"),
            ]))
        #expect(agent.name == "Terminal")
    }

    @Test func aProgramConnectingDirectlyIsItself() throws {
        let agent = try #require(AgentIdentity.resolve([process(9, "python3"), process(8, "zsh")]))
        #expect(agent.name == "Unknown program (python3)")
        #expect(AgentIdentity.resolve([]) == nil)
    }

    @Test func signaturesMatchByTeamAndIdentifierIncludingHelpers() throws {
        let t3 = try #require(KnownAgent.all.first { $0.name == "T3 Code" })
        #expect(t3.matches(team: "ARK85ZXQ4Z", identifier: "com.t3tools.t3code"))
        #expect(t3.matches(team: "ARK85ZXQ4Z", identifier: "com.t3tools.t3code.helper"))
        #expect(!t3.matches(team: "ARK85ZXQ4Z", identifier: "com.t3tools.t3codex"))
        #expect(!t3.matches(team: "EVILTEAM00", identifier: "com.t3tools.t3code"))
        #expect(KnownAgent.matching(team: nil, identifier: "com.apple.Terminal")?.name == "Terminal")
        #expect(KnownAgent.matching(team: "2DC432GLL2", identifier: "codex")?.kind == .agent)
    }

    @Test func requirementsPinTheTeamOrApple() throws {
        let claude = try #require(KnownAgent.matching(team: "Q6L2SF6YDW", identifier: "com.anthropic.claude-code"))
        #expect(
            claude.requirement(forIdentifier: "com.anthropic.claude-code")
                == "anchor apple generic and identifier \"com.anthropic.claude-code\" and "
                + "certificate leaf[subject.OU] = \"Q6L2SF6YDW\"")
        let terminal = try #require(KnownAgent.matching(team: nil, identifier: "com.apple.Terminal"))
        #expect(
            terminal.requirement(forIdentifier: "com.apple.Terminal")
                == "anchor apple and identifier \"com.apple.Terminal\"")
    }

    // A command started detached: `( computer app Notes & )` leaves `computer` alone under launchd.

    @Test func aDetachedCommandIsNamedByTheAppResponsibleForIt() throws {
        let t3 = process(50, "T3 Code (Nightly)", "T3 Code")
        let agent = try #require(AgentIdentity.resolve([process(9, "computer")], responsible: t3))
        #expect(agent.name == "T3 Code")
        #expect(agent.process.pid == 9)
        let unknown = try #require(AgentIdentity.resolve([process(9, "computer")], responsible: process(50, "node")))
        #expect(unknown.name == "Unknown program (computer)")
        #expect(AgentIdentity.isCut([process(9, "computer"), process(8, "zsh")]))
        #expect(!AgentIdentity.isCut([process(9, "computer"), process(8, "python3")]))
    }

    /// The live demo: Codex in T3 Code ran `( computer app Notes & )` and the first-contact card
    /// said "Unknown program".
    @Test func aDetachedCommandInASessionIsTheAgentVerifiedEarlierInIt() async {
        let callers = VerifiedCallers(alive: { _ in true })
        let t3 = process(50, "T3 Code (Nightly)", "T3 Code")
        let thread = SessionKey("t3:thread")
        let first = await ClientConnection.identify(
            [process(5, "computer"), process(4, "zsh"), process(3, "codex", "Codex"), t3],
            responsible: t3, claimed: thread, callers: callers)
        #expect(first.name == "Codex")
        let detached = await ClientConnection.identify(
            [process(9, "computer")], responsible: t3, claimed: thread, callers: callers)
        #expect(detached == first)
    }

    @Test func theSessionKeyAloneNeverNamesACaller() async {
        let callers = VerifiedCallers(alive: { _ in true })
        let t3 = process(50, "T3 Code (Nightly)", "T3 Code")
        let thread = SessionKey("t3:thread")
        _ = await ClientConnection.identify(
            [process(5, "computer"), process(3, "codex", "Codex"), t3], responsible: t3, claimed: thread,
            callers: callers)
        // Another session's key.
        let other = await ClientConnection.identify(
            [process(9, "computer")], responsible: t3, claimed: SessionKey("t3:other"), callers: callers)
        #expect(other.name == "T3 Code")
        // The same key from a program another app started.
        let terminal = process(60, "Terminal", "Terminal")
        let elsewhere = await ClientConnection.identify(
            [process(9, "computer")], responsible: terminal, claimed: thread, callers: callers)
        #expect(elsewhere.name == "Terminal")
        // The same key from a program whose own ancestry names it: it is that program.
        let script = await ClientConnection.identify(
            [process(9, "computer"), process(8, "python3"), process(7, "zsh")], responsible: t3, claimed: thread,
            callers: callers)
        #expect(script.name == "Unknown program (python3)")
    }

    @Test func anAgentThatExitedNamesNoOneAfterIt() async {
        let callers = VerifiedCallers(alive: { $0.pid != 3 })
        let t3 = process(50, "T3 Code (Nightly)", "T3 Code")
        let thread = SessionKey("t3:thread")
        _ = await ClientConnection.identify(
            [process(5, "computer"), process(3, "codex", "Codex"), t3], responsible: t3, claimed: thread,
            callers: callers)
        let detached = await ClientConnection.identify(
            [process(9, "computer")], responsible: t3, claimed: thread, callers: callers)
        #expect(detached.name == "T3 Code")
    }

    @Test(arguments: [false, true])
    func aCallerWalkContinuesPastAnAppAndStopsAtAVerifiedAgent(hasAgent: Bool) {
        let ancestors = [
            process(5, "computer"), process(4, "Terminal", "Terminal"),
            process(3, "codex", hasAgent ? "Codex" : nil), process(2, "launcher"),
        ]
        var inspected: [Int32] = []
        let chain = ProcessAncestry.chain(from: 5) { pid in
            inspected.append(pid)
            return ancestors.first { $0.process.pid == pid }.map { ($0, pid - 1) }
        }
        #expect(inspected == (hasAgent ? [5, 4, 3] : [5, 4, 3, 2]))
        #expect(AgentIdentity.resolve(chain) == AgentIdentity.resolve(ancestors))
    }

    /// The real walk of this test process: it reaches past the test runner to a shell or an app,
    /// and every process in it has a start time.
    @Test func theRealWalkReadsThisProcessAndItsParents() {
        let chain = ProcessAncestry.chain(from: getpid())
        #expect(chain.count >= 2)
        #expect(chain.first?.process.pid == getpid())
        #expect(chain.allSatisfy { $0.process.startMicroseconds > 0 })
    }
}

struct EventOriginTests {
    private let host: Int32 = 1_000

    private func parent(_ pid: Int32) -> Int32? {
        pid == 1_001 ? host : 1
    }

    private func name(_ pid: Int32) -> String? {
        pid == 5_005 ? "SkyComputerUseService" : "Typinator"
    }

    @Test func hardwareInputIsTheUsers() {
        #expect(EventOrigin.isUser(source: 0, marker: 0, hostPID: host, parentOf: parent, nameOf: name))
    }

    @Test func inputFromTheHostOrItsChildrenIsNot() {
        #expect(!EventOrigin.isUser(source: host, marker: 0, hostPID: host, parentOf: parent, nameOf: name))
        #expect(!EventOrigin.isUser(source: 1_001, marker: 0, hostPID: host, parentOf: parent, nameOf: name))
    }

    @Test func anotherProgramsInputCountsAsTheUsers() {
        #expect(EventOrigin.isUser(source: 4_242, marker: 0, hostPID: host, parentOf: parent, nameOf: name))
        #expect(
            !EventOrigin.isUser(
                source: 4_242, marker: 0, hostPID: host, target: 4_242, parentOf: parent, nameOf: name))
    }

    @Test func anotherAgentsComputerUseIsNotTheUser() {
        #expect(!EventOrigin.isUser(source: 5_005, marker: 0, hostPID: host, parentOf: parent, nameOf: name))
    }

    @Test func theEnginesMarkIsOurs() {
        #expect(
            !EventOrigin.isUser(
                source: 4_242, marker: EventOrigin.ownMarkers.first { $0 != UserActivityTap.selfTestMarker } ?? 0,
                hostPID: host, parentOf: parent, nameOf: name))
    }

    @Test func markedInputIsOursWhereverItWasPosted() {
        let marker = UserActivityTap.selfTestMarker
        #expect(!EventOrigin.isUser(source: 0, marker: marker, hostPID: host, parentOf: parent, nameOf: name))
    }
}
