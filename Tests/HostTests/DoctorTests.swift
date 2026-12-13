// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Testing
import Wire

@testable import Host

struct DoctorTests {
    private let host = Software(name: "Front Desk", version: "0.1.0")
    private let off = [
        PermissionStatus(permission: .accessibility, granted: false),
        PermissionStatus(permission: .screenRecording, granted: false),
    ]
    private let on = [
        PermissionStatus(permission: .accessibility, granted: true),
        PermissionStatus(permission: .screenRecording, granted: true),
    ]
    private let safe = SafetyStatus(
        stopShortcut: .ready, activity: .ready, secureInput: false, secureInputHolder: nil, screen: .unlocked,
        keyboard: .yours, displayAwake: false)

    private func doctor(_ engine: FakeEngine, safety: SafetyStatus? = nil) -> Doctor {
        let safety = safety ?? safe
        return Doctor(engine: engine, bundleID: "com.usealmanac.computeruse.dev", safety: { safety })
    }

    @Test func aHealthyEngineAttributedToTheHostIsReady() async {
        let engine = FakeEngine(
            answer: .success(EngineHealth(version: "0.63.2", commit: "ae3caac7e", attributedToHost: true)))
        let report = await doctor(engine)
            .report(deadline: Deadline(fromNow: .seconds(1)))
        #expect(report.engine == EngineStatus(state: .ready, version: "0.63.2", commit: "ae3caac7e"))
    }

    @Test func anEngineAttributedToATerminalIsNotReady() async {
        let engine = FakeEngine(answer: .success(EngineHealth(version: "0.63.2", commit: nil, attributedToHost: false)))
        let report = await doctor(engine)
            .report(deadline: Deadline(fromNow: .seconds(1)))
        #expect(report.engine.state == .attributedElsewhere)
        #expect(!report.isReady)
    }

    @Test func anEngineThatCannotStartIsUnavailable() async {
        let engine = FakeEngine(answer: .failure(.unavailable(reason: "missing")))
        let report = await doctor(engine)
            .report(deadline: Deadline(fromNow: .seconds(1)))
        #expect(report.engine == EngineStatus(state: .unavailable))
        #expect(report.output.contains("✗ Reading apps and sending input: did not start"))
    }

    @Test func switchesOffAreNamedByBenefitAndTheNextStepIsGiven() {
        let text = Doctor.text(
            host: host, bundleID: "com.usealmanac.computeruse.dev", macOS: "14.6.0", permissions: off,
            engine: EngineStatus(state: .ready, version: "0.63.1", commit: "4d1444cc28b2"), safety: safe)
        #expect(text.contains("✗ Let agents use your apps (macOS Accessibility): off"))
        #expect(text.contains("✗ Let agents see the apps they work in (macOS Screen Recording): off"))
        #expect(text.contains("✓ Reading apps and sending input: ready (0.63.1, 4d1444c)"))
        #expect(text.hasSuffix("Open Front Desk in Finder to finish Accessibility setup."))
    }

    @Test func limitedModeReportsItsCapabilityAndOneAction() throws {
        let permissions = [on[0], off[1]]
        let ready = EngineStatus(state: .ready)
        let report = Doctor.text(
            host: host, bundleID: "test", macOS: "14.6.0", permissions: permissions,
            engine: ready, safety: safe)
        #expect(DoctorReport.isReady(permissions: permissions, engine: ready, safety: safe))
        #expect(report.contains(SetupDecision.limitedMessage))
        #expect(report.hasSuffix("To turn on screen access, choose Turn On Screen Access in the Front Desk menu."))
        let problem = Problem.screenAccessOff
        #expect(problem.type == .screenAccessOff)
        #expect(problem.effect == .none)
        #expect(problem.exitStatus == 77)
        #expect(try WireCoding.decode(Problem.self, from: JSONEncoder().encode(problem)) == problem)
    }

    @Test(arguments: [false, true])
    func wrongPathNamesTheActualAndExpectedCommands(screenLater: Bool) async {
        let engine = FakeEngine(
            answer: .success(
                EngineHealth(version: "0.63.2", commit: nil, attributedToHost: true)))
        var doctor = doctor(engine)
        doctor.bundle = URL(filePath: "/Applications/Fixture.app")
        let permissions = on
        doctor.permissionStatus = { permissions }
        doctor.facts = {
            .init(installed: true, live: [.accessibility: true, .screenRecording: true], screenLater: screenLater)
        }
        let report = await doctor.report(
            deadline: Deadline(fromNow: .seconds(1)), commandOnPath: "/test-prefix/bin/computer")
        #expect(!report.isReady)
        #expect(report.output.contains("computer on PATH: /test-prefix/bin/computer"))
        #expect(report.output.contains(SetupDecision.limitedMessage) == screenLater)
        #expect(
            report.output.hasSuffix(
                "Run “/Applications/Fixture.app/Contents/Helpers/computer” instead of the command on PATH."))
    }

    @Test func everythingOnIsReady() {
        let text = Doctor.text(
            host: host, bundleID: "com.usealmanac.computeruse", macOS: "15.1.0", permissions: on,
            engine: EngineStatus(state: .ready, version: "0.63.2", commit: nil), safety: safe)
        #expect(text.contains("✓ Stop shortcut ⌃⌘⎋: ready"))
        #expect(text.contains("✓ Noticing when the user takes over: ready"))
        #expect(text.contains("✓ Typing: not blocked"))
        #expect(text.contains("✓ Screen: unlocked"))
        #expect(text.hasSuffix("Ready."))
    }

    @Test func aLockedScreenOrABlindTapIsNotReady() {
        let ready = EngineStatus(state: .ready, version: "0.63.2", commit: nil)
        let locked = SafetyStatus(
            stopShortcut: .ready, activity: .ready, secureInput: false, secureInputHolder: nil, screen: .locked,
            keyboard: .yours, displayAwake: false)
        let blind = SafetyStatus(
            stopShortcut: .ready, activity: .noKeyPresses, secureInput: false, secureInputHolder: nil,
            screen: .unlocked,
            keyboard: .yours, displayAwake: false
        )
        for safety in [locked, blind] {
            #expect(!DoctorReport.isReady(permissions: on, engine: ready, safety: safety))
            let text = Doctor.text(
                host: host, bundleID: "b", macOS: "14.6.0", permissions: on, engine: ready, safety: safety)
            #expect(text.hasSuffix("Not ready. Tell the user what the lines marked ✗ say."))
        }
    }

    @Test func secureInputWarnsButDoesNotStopAgents() {
        let ready = EngineStatus(state: .ready, version: "0.63.2", commit: nil)
        let secure = SafetyStatus(
            stopShortcut: .taken, activity: .ready, secureInput: true, secureInputHolder: "1Password",
            screen: .unlocked,
            keyboard: .yours, displayAwake: false
        )
        #expect(DoctorReport.isReady(permissions: on, engine: ready, safety: secure))
        let text = Doctor.text(
            host: host, bundleID: "b", macOS: "14.6.0", permissions: on, engine: ready, safety: secure)
        #expect(
            text.contains("! Secure input is on (macOS reports 1Password). Keys and text entry are paused."))
        #expect(text.contains("Noticing when the user takes over: ready (mouse events and keyboard activity timing)"))
        #expect(text.contains("✗ Stop shortcut ⌃⌘⎋: another app already uses it."))
    }

    /// The golden doctor transcript carries text the host rendered; it must be what the host renders.
    @Test func theGoldenDoctorReplyMatchesTheRendering() throws {
        let transcript = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Transcripts/doctor-switches-off.jsonl")
        let replyLine = try String(contentsOf: transcript, encoding: .utf8).split(separator: "\n")[3]
        let reply = try WireCoding.decode(ReplyEnvelope<DoctorReport>.self, from: Data(replyLine.utf8))
        let golden = try reply.outcome.get()
        let text = Doctor.text(
            host: golden.host, bundleID: golden.bundleID, macOS: golden.macOS, permissions: golden.permissions,
            engine: golden.engine, safety: golden.safety)
        #expect(text == golden.output)
    }

    @Test func theReportSaysWhetherTheDisplayIsKeptOnNow() {
        let ready = EngineStatus(state: .ready, version: "0.63.2", commit: nil)
        for (held, line) in [
            (true, "✓ Display: stays on while an agent works in an app (an agent is working now)"),
            (false, "✓ Display: stays on while an agent works in an app (no agent is working now)"),
        ] {
            let safety = SafetyStatus(
                stopShortcut: .ready, activity: .ready, secureInput: false, secureInputHolder: nil, screen: .unlocked,
                keyboard: .yours, displayAwake: held)
            let text = Doctor.text(
                host: host, bundleID: "b", macOS: "14.6.0", permissions: on, engine: ready, safety: safety)
            #expect(text.contains(line))
            #expect(DoctorReport.isReady(permissions: on, engine: ready, safety: safety))
        }
    }

    @Test func browserProfilesAppearInDoctorOutput() {
        let ready = EngineStatus(state: .ready, version: "0.63.2", commit: nil)
        let disconnected = Doctor.text(
            host: host, bundleID: "b", macOS: "15.1.0", permissions: on, engine: ready, safety: safe,
            browserProfiles: [])
        #expect(disconnected.contains("! Browser: Chrome extension not connected yet"))
        #expect(disconnected.hasSuffix("Ready."))

        let connected = Doctor.text(
            host: host, bundleID: "b", macOS: "15.1.0", permissions: on, engine: ready, safety: safe,
            browserProfiles: [
                BrowserProfileInfo(
                    id: "chrome:Profile 1", browser: "Chrome", profile: "Personal", fileAccessAllowed: true,
                    verifiedUploads: true,
                    tabCount: 6, attachedCount: 0)
            ])
        #expect(connected.contains("✓ Browser: Chrome — Personal (6 tabs, uploads ready)"))
        #expect(connected.hasSuffix("Ready."))
    }
}
