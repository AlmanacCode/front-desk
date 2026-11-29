// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Testing
import Wire

@testable import Core

/// An app that is not running is opened behind the person's app, unless it brings itself to the
/// front when it opens: then nothing opens it, and the agent is told to ask the person.
struct OpeningTests {
    private let slack = App(
        pid: App.notRunning, name: "Slack", bundleID: "com.tinyspeck.slackmacgap", path: "/Applications/Slack.app")
    private let calculator = App(
        pid: App.notRunning, name: "Calculator", bundleID: "com.apple.calculator",
        path: "/System/Applications/Calculator.app")

    private func find(_ name: String, opensInFront: Set<String>) async -> (Result<App, any Error>, [App]) {
        let engine = ScriptedEngine()
        await engine.adding([slack, calculator])
        var mac = MacAccess.calm()
        mac.launch = { await engine.open($0) }
        mac.opensInFront = { opensInFront.contains($0.name) }
        let finder = AppFinder(engine: engine, mac: mac)
        let result: Result<App, any Error>
        do {
            result = .success(try await finder.app(named: name, deadline: Deadline(fromNow: .seconds(5))) { _ in }.app)
        } catch {
            result = .failure(error)
        }
        return (result, await engine.launched)
    }

    @Test func anAppThatOpensInFrontIsNotOpened() async throws {
        let (result, launched) = await find("Slack", opensInFront: ["Slack"])
        #expect(launched.isEmpty)
        let error = try #require(result.failure as? CallError)
        let problem = error.problem
        #expect(problem.type == .needsFront)
        #expect(problem.effect == Problem.Effect.none)
        #expect(problem.exitStatus == 77)
        #expect(
            problem.detail
                == "Slack brings itself to the front when it opens, so Front Desk did not open it: Front Desk never "
                + "brings an app forward. Ask the user to open Slack, then run `computer app Slack` again.")
    }

    @Test func anyOtherAppIsOpenedBehindThePerson() async throws {
        let (result, launched) = await find("Calculator", opensInFront: ["Slack"])
        #expect(launched.map(\.name) == ["Calculator"])
        #expect(try result.get().isRunning)
    }

    @Test func aRunningAppIsNeverOpenedAgain() async throws {
        let engine = ScriptedEngine()
        var mac = MacAccess.calm()
        let running = App(pid: 42, name: "Slack", bundleID: "com.tinyspeck.slackmacgap")
        mac.runningApps = { [running] }
        mac.opensInFront = { _ in true }
        let chosen = try await AppFinder(engine: engine, mac: mac).app(
            named: "Slack", deadline: Deadline(fromNow: .seconds(1))
        ) { _ in }
        #expect(chosen.app == running)
        #expect(!chosen.launched)
        #expect(await engine.launched.isEmpty)
    }
}

/// The person brings an app forward with a click or the keyboard; with neither just before, the
/// app came forward by itself.
struct FrontTakerTests {
    @Test func aClickJustBeforeIsThePersons() {
        #expect(FrontTaker.of(sinceClick: .milliseconds(200), sinceKey: nil) == .person)
    }

    @Test func aKeyJustBeforeIsThePersons() {
        // ⌘-Tab switches as ⌘ is let go; a launcher opens an app on Return.
        #expect(FrontTaker.of(sinceClick: .seconds(40), sinceKey: .milliseconds(30)) == .person)
    }

    @Test func nothingFromThePersonIsTheApps() {
        #expect(FrontTaker.of(sinceClick: nil, sinceKey: nil) == .app)
        #expect(FrontTaker.of(sinceClick: .seconds(3), sinceKey: .seconds(2)) == .app)
    }
}

extension Result {
    fileprivate var failure: Failure? {
        if case .failure(let error) = self { return error }
        return nil
    }
}
