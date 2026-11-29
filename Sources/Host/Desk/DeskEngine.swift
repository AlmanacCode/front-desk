// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// The engine with the agent desk in front of it. Before an agent's input reaches an app, the
/// desk is up and watching that app's new windows, so a window the input opens is caught as it
/// appears. Before any call reaches an app, the first desk display is up and the Mac has settled
/// after it: an app busy with a new display does not answer. Everything else passes through.
struct DeskEngine: Engine {
    let inner: any Engine
    let desk: AgentDesk

    func perform(
        _ input: EngineInput, to destination: Destination, nameTag: String, deadline: Deadline
    ) async throws(EngineError) {
        await desk.prepared()
        await desk.willAct(on: destination.pid)
        do {
            try await inner.perform(input, to: destination, nameTag: nameTag, deadline: deadline)
        } catch {
            await desk.didAct(on: destination.pid)
            throw error
        }
        await desk.didAct(on: destination.pid)
    }

    func health(deadline: Deadline) async throws(EngineError) -> EngineHealth {
        try await inner.health(deadline: deadline)
    }

    func apps(deadline: Deadline) async throws(EngineError) -> [App] {
        try await inner.apps(deadline: deadline)
    }

    func windows(of pid: Int32, deadline: Deadline) async throws(EngineError) -> [WindowListing] {
        await desk.prepared()
        return try await inner.windows(of: pid, deadline: deadline)
    }

    func read(_ window: Window, nameTag: String, deadline: Deadline) async throws(EngineError) -> WindowRead {
        await desk.prepared()
        return try await inner.read(window, nameTag: nameTag, deadline: deadline)
    }

    func screenshot(
        _ window: Window, nameTag: String, file: URL, longestSide: Int, deadline: Deadline
    ) async throws(EngineError) -> ScreenshotFile {
        await desk.prepared()
        return try await inner.screenshot(
            window, nameTag: nameTag, file: file, longestSide: longestSide, deadline: deadline)
    }

    func giveKeyboardBack(to pid: Int32, window: Int?, deadline: Deadline) async throws(EngineError) {
        try await inner.giveKeyboardBack(to: pid, window: window, deadline: deadline)
    }

    func cancelInFlight() async -> Bool { await inner.cancelInFlight() }

    func startCursor(nameTag: String, deadline: Deadline) async throws(EngineError) {
        try await inner.startCursor(nameTag: nameTag, deadline: deadline)
    }

    func endCursor(nameTag: String) async { await inner.endCursor(nameTag: nameTag) }

    func shutdown() async { await inner.shutdown() }
}
