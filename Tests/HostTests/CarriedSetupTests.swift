// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

@testable import Host

/// Setup in a copy that another app carries: that app does the onboarding, so this one shows none and
/// asks for nothing beyond the macOS switches.
@MainActor
struct CarriedSetupTests {
    private static let standalone = URL(filePath: "/Applications/Front Desk.app")
    private static let carried = URL(
        filePath: "/Applications/Almanac.app/Contents/Helpers/Almanac Computer Use.app")

    private func setup(_ bundle: URL, on: Set<Permission>) -> Setup {
        Setup(
            supportDirectory: URL(filePath: NSTemporaryDirectory()), bundle: bundle,
            switches: { Permission.allCases.map { PermissionStatus(permission: $0, granted: on.contains($0)) } })
    }

    /// macOS 15 asks for consent on the first capture, which Front Desk collects in its window. A carried
    /// copy has no such window, so nothing may wait for it.
    @Test func screenRecordingAloneAllowsScreenshots() async {
        #expect(UserDefaults.standard.string(forKey: "setupScreenCapturePath") == nil)
        let carried = setup(Self.carried, on: [.accessibility, .screenRecording])
        #expect(carried.decision.allowsScreen)
        #expect(carried.decision.step == .finish)
        #expect(carried.screenProblem == nil)
        #expect(!setup(Self.carried, on: [.accessibility]).decision.allowsScreen)
        let standalone = setup(Self.standalone, on: [.accessibility, .screenRecording])
        #expect(standalone.decision.allowsScreen == !ScreenAccessCheck.needsConsent)

        let report = await report(carried, on: [.accessibility, .screenRecording])
        #expect(report.isReady)
        #expect(!report.output.contains(SetupDecision.limitedMessage))
        #expect(report.output.hasSuffix("Ready."))
    }

    @Test func noWayInOpensTheSetupWindow() {
        for on: Set<Permission> in [[], [.accessibility], [.accessibility, .screenRecording]] {
            let setup = setup(Self.carried, on: on)
            var settingsShown = false
            setup.showSettings = { settingsShown = true }
            setup.launched(.user)
            setup.launched(.agent)
            setup.reopened()
            setup.startForAgent()
            #expect(!setup.isWindowVisible)
            #expect(!settingsShown)
            #expect(!setup.isUnfinished)
        }
    }

    @Test func onlyAStandaloneCopyConnectsAgents() {
        for (bundle, expected) in [(Self.carried, 0), (Self.standalone, 1)] {
            let setup = setup(bundle, on: [.accessibility, .screenRecording])
            var connected = 0
            setup.connect = { _ in
                connected += 1
                return AgentConnections.Result(agents: [], command: nil)
            }
            setup.connectAgents()
            #expect(connected == expected)
        }
    }

    @Test func aCallWithoutAccessibilityIsAnsweredAtOnceWithoutACard() async throws {
        let setup = setup(Self.carried, on: [])
        let card = SetupCard(onScreen: false)
        let gate = SetupGate(setup: setup, card: card)
        let problem = try #require(await admit(gate))
        #expect(problem.type == .permissionMissing)
        #expect(problem.exitStatus == 77)
        #expect(problem.detail.contains("System Settings > Privacy & Security > Accessibility"))
        #expect(gate.openSetup().contains("System Settings > Privacy & Security > Accessibility"))
        #expect(card.form == nil)

        let report = await report(setup, on: [])
        #expect(!report.isReady)
        #expect(report.output.hasSuffix(SystemSettings.instruction(.accessibility)))
    }

    /// Moving the app, not a switch, is what helps here.
    @Test func aCopyOutsideApplicationsIsInTheWrongLocation() async throws {
        let bundle = URL(filePath: "/Volumes/Almanac/Almanac.app/Contents/Helpers/Almanac Computer Use.app")
        let card = SetupCard(onScreen: false)
        let gate = SetupGate(setup: setup(bundle, on: [.accessibility, .screenRecording]), card: card)
        let problem = try #require(await admit(gate))
        #expect(problem.type == .wrongLocation)
        #expect(problem.exitStatus == 77)
        #expect(problem.detail.contains("/Volumes/Almanac/Almanac.app. "))
        #expect(problem.detail.hasSuffix(InstalledApp.moveInstruction))
        #expect(card.form == nil)
    }

    private func admit(_ gate: SetupGate) async -> Problem? {
        await gate.admit(
            agent: "Claude Code", session: SessionKey("s"), app: "Notes", shell: .claudeCode,
            deadline: Deadline(fromNow: .seconds(5)))
    }

    private func report(_ setup: Setup, on: Set<Permission>) async -> DoctorReport {
        let engine = FakeEngine(
            answer: .success(EngineHealth(version: "0.63.2", commit: nil, attributedToHost: true)))
        let safety = SafetyStatus(
            stopShortcut: .ready, activity: .ready, secureInput: false, secureInputHolder: nil, screen: .unlocked,
            keyboard: .yours, displayAwake: false)
        var doctor = Doctor(engine: engine, bundleID: "test", bundle: Self.carried, safety: { safety })
        doctor.facts = { await setup.facts }
        doctor.permissionStatus = {
            Permission.allCases.map { PermissionStatus(permission: $0, granted: on.contains($0)) }
        }
        return await doctor.report(deadline: Deadline(fromNow: .seconds(1)))
    }
}
