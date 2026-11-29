// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import Foundation
import Wire

/// An engine that answers `health` from a script and has no apps.
struct FakeEngine: Engine {
    let answer: Result<EngineHealth, EngineError>

    func health(deadline: Deadline) async throws(EngineError) -> EngineHealth {
        try answer.get()
    }

    func apps(deadline: Deadline) async throws(EngineError) -> [App] { [] }

    func windows(of pid: Int32, deadline: Deadline) async throws(EngineError) -> [WindowListing] { [] }

    func launch(_ app: App, deadline: Deadline) async throws(EngineError) -> App { throw .refused(.appNotFound) }

    func read(_ window: Window, nameTag: String, deadline: Deadline) async throws(EngineError) -> WindowRead {
        throw .refused(.windowGone)
    }

    func screenshot(
        _ window: Window, nameTag: String, file: URL, longestSide: Int, deadline: Deadline
    ) async throws(EngineError) -> ScreenshotFile {
        throw .refused(.windowGone)
    }

    func perform(
        _ input: EngineInput, to destination: Destination, nameTag: String, deadline: Deadline,
        connected: @escaping @Sendable () -> Bool
    ) async throws(EngineError) {
        throw .refused(.windowGone)
    }

    func giveKeyboardBack(to pid: Int32, window: Int?, deadline: Deadline) async throws(EngineError) {}

    func cancelInFlight() async -> Bool { false }

    func startCursor(nameTag: String, deadline: Deadline) async throws(EngineError) {}

    func endCursor(nameTag: String) async {}

    func shutdown() async {}
}

extension MacAccess {
    /// A Mac with nothing focused and an unlocked screen.
    static let quiet = MacAccess(
        focus: { _ in .none },
        focusedWindow: { _ in nil },
        watchSettle: { _, _ in SettleWait { _ in } },
        keyboard: Keyboard(
            before: { _ in KeyboardFocus(front: nil) }, now: { KeyboardFocus(front: nil) }, giveBack: { _, _ in true },
            reachesRemotePanel: { _, _ in false }),
        macState: { MacState(screen: .unlocked, secureInput: .off) }, lastUserInput: { _ in nil },
        lastUserInputAnywhere: { nil },
        windows: { _ in AccessibilityWindows() })
}
