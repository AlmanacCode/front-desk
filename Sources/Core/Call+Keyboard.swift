// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// "Your keyboard stays yours", for every input. Every command, every batch line and every call
/// from code sends its input through `deliver`, and `deliver` runs it inside `keepingKeyboard`:
/// this is the one place that measures what an input did to the person's keyboard.
extension Call {
    /// Runs one input between two readings of the person's keyboard: just before it, and after the
    /// app settled. If the input moved the keyboard away from where the person had it, it is given
    /// back at once, the move is logged, the input fails with `keyboard_returned` (never a
    /// success), and keys and text to the window that took it are refused with `needs_front` from
    /// then on.
    func keepingKeyboard(
        _ focus: SessionState.Focus, _ run: inout Progress, _ input: (inout Progress) async throws -> Void
    ) async throws {
        let reading = clock.now()
        let before = await mac.keyboard.before([focus.app.pid, focus.pid])
        run.trace.add("keyboard", since: reading, now: clock.now())
        let started = clock.now()
        do {
            try await input(&run)
        } catch {
            try await checkKeyboard(before, since: started, focus, &run, sent: Self.maySend(error))
            throw error
        }
        try await checkKeyboard(before, since: started, focus, &run, sent: true)
    }

    private func checkKeyboard(
        _ before: KeyboardFocus, since started: ContinuousClock.Instant, _ focus: SessionState.Focus,
        _ run: inout Progress, sent: Bool
    ) async throws {
        let reading = clock.now()
        let after = await mac.keyboard.now()
        run.trace.add("keyboard", since: reading, now: clock.now())
        let last = mac.lastUserInputAnywhere()
        let acted = last.map { $0.at >= started } ?? false
        let verdict = KeyboardVerdict.of(
            before: before, after: after, targets: [focus.app.pid, focus.pid], personActed: acted,
            personClicked: acted && last?.typing == false)
        switch verdict {
        case .kept, .movedByPerson:
            return
        case .returnedMeanwhile(.stop):
            throw SessionError.stopped
        case .returnedMeanwhile(.personActed):
            throw KeyboardError.personActed(app: focus.app.name)
        case .returnedMeanwhile(.input):
            throw KeyboardError.taken(app: focus.app.name, returned: true, sent: sent)
        case .taken(let holder):
            let returned = await mac.keyboard.giveBack(before, .input)
            Log.sessions.error(
                "An input to \(focus.app.name, privacy: .public) moved the user's keyboard from process \(String(describing: before.owner), privacy: .public) to \(String(describing: holder), privacy: .public); \(returned ? "gave it back" : "could not give it back", privacy: .public)"
            )
            run.state.keyboardTakers.formUnion([focus.app.pid, focus.pid])
            if let holder, holder != before.front { run.state.keyboardTakers.insert(holder) }
            await sessions.note(.keyboardReturned, app: focus.app.name, session: session)
            throw KeyboardError.taken(app: focus.app.name, returned: returned, sent: sent)
        }
    }

    /// Whether keys and text would take the person's keyboard, so they are refused before anything
    /// is sent: a window another process draws (a sandboxed app's Save panel) takes the keyboard
    /// when it is made key in the background, and so does a window that took it once already.
    func keysNeedFront(_ input: EngineInput, _ focus: SessionState.Focus, _ run: Progress) async -> Bool {
        if focus.pid != focus.app.pid { return true }
        if !run.state.keyboardTakers.isDisjoint(with: [focus.app.pid, focus.pid]) { return true }
        guard input.reachesKeyboardFocus, let window = focus.window else { return false }
        return await mac.keyboard.reachesRemotePanel(focus.app.pid, window.number)
    }

    /// Whether an input that failed this way may still have reached the app. A refusal, or a
    /// check before the input, sent nothing.
    static func maySend(_ error: any Error) -> Bool {
        switch error {
        case EngineError.refused, EngineError.appUnavailable, EngineError.unavailable: false
        case is CallError, is SessionError, is InputError: false
        default: true
        }
    }
}
