// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

/// The person's held Shift, Control, Option or Command belongs to the whole Mac: an app reads
/// it while it handles the agent's input (Option for a button's other action, Shift to extend a
/// selection, Command to open a link in a new window), whatever flags the input itself carries.
/// A held mouse button is the person in the middle of a click or a drag: an agent's click that
/// made its app believe it was active then also received the end of the person's drag. So an
/// input waits for the person to let go, for at most `Timing.heldModifierWait`, and then stops
/// with `user_acting`; the agent runs it again.
extension Call {
    func waitWhileModifiersHeld(_ focus: SessionState.Focus) async throws {
        guard mac.macState().modifiersHeld else { return }
        let until = clock.now() + min(Timing.heldModifierWait, deadline.remaining - Timing.lineReserve)
        while mac.macState().modifiersHeld {
            guard clock.now() < until else {
                throw SessionError.userActing(app: focus.app.name, typing: true, appKnown: false)
            }
            try await clock.sleep(Timing.userPoll)
        }
    }
}
