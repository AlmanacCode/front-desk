// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import ApplicationServices
import Core
import Foundation

/// ViewBridgeAuxiliary takes key focus on behalf of many apps. The process
/// alone cannot tell us whose dialog it is. Its focused accessibility element
/// identifies the client, but can appear several frames after the notification.
struct SharedPanelFocus: Sendable {
    let bridge: Int32
    let token: Int32
    let front: Int32
    let watched: Set<Int32>
    let deadline: ContinuousClock.Instant

    enum Decision: Equatable {
        case waitForView, release, ignore
    }

    func decide(
        holder: Int32?, currentFront: Int32?, currentToken: Int32?, currentWatch: Set<Int32>,
        owner: Int32?, now: ContinuousClock.Instant
    ) -> Decision {
        guard now < deadline, currentToken == token, let holder, currentFront == front,
            !watched.isDisjoint(with: currentWatch)
        else { return .ignore }
        // A popup menu can announce itself through the bridge while the
        // window server names the client itself as the actual key holder.
        if holder != bridge {
            return holder != front && watched.contains(holder) && currentWatch.contains(holder) ? .release : .ignore
        }
        guard let owner else { return .waitForView }
        guard owner != front, owner != bridge, watched.contains(owner), currentWatch.contains(owner)
        else { return .ignore }
        return .release
    }

    private static let queue = DispatchQueue(label: "FrontDesk.panelFocus", qos: .userInteractive)

    /// Never make a blocking accessibility call on the event tap. Recheck
    /// ownership after the read, including the specific window-server token.
    func check(
        after delay: Duration = .zero,
        current: @escaping @Sendable () -> (token: Int32?, watched: Set<Int32>),
        release: @escaping @Sendable (Int32) -> Void
    ) {
        Self.queue.asyncAfter(deadline: .now() + delay.timeInterval) {
            guard ContinuousClock.now < deadline, current().token == token else { return }
            let owner =
                KeyboardReading.keyFocusProcess() == bridge
                ? KeyboardReading.focusedElementProcess(of: AXUIElementCreateApplication(bridge)) : nil
            let snapshot = current()
            switch decide(
                holder: KeyboardReading.keyFocusProcess(), currentFront: KeyboardReading.frontProcess(),
                currentToken: snapshot.token, currentWatch: snapshot.watched, owner: owner, now: .now)
            {
            case .release: release(token)
            case .waitForView: check(after: Timing.panelFocusPoll, current: current, release: release)
            case .ignore: break
            }
        }
    }
}
