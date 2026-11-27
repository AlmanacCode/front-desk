// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Wire

/// Resolves the next step from observed facts. A fresh answer can stop work or ask for a
/// restart. Only a live grant can enable the corresponding operation.
struct SetupDecision: Equatable, Sendable {
    static let limitedMessage =
        "Screen access off: agents can read and operate apps, but no screenshots or live view."

    enum Step: Equatable, Sendable {
        case move
        case chooseCopy
        case permission(Permission)
        case repair(Permission)
        case restart(Permission)
        case reopen(Permission)
        case finish
    }

    struct Facts: Sendable {
        var installed: Bool
        var wrongCopy = false
        var live: [Permission: Bool]
        var fresh: [Permission: Bool] = [:]
        var attempted: Set<Permission> = []
        var acknowledged: Set<Permission> = []
        var screenLater = false
        var capturePending = false
    }

    let step: Step
    let allowsApps: Bool
    let allowsScreen: Bool

    init(_ facts: Facts) {
        let installed = facts.installed && !facts.wrongCopy
        allowsApps = installed && facts.live[.accessibility] == true && facts.fresh[.accessibility] != false
        allowsScreen =
            allowsApps && !facts.screenLater && !facts.capturePending
            && facts.live[.screenRecording] == true && facts.fresh[.screenRecording] != false
        guard facts.installed else {
            step = .move
            return
        }
        guard !facts.wrongCopy else {
            step = .chooseCopy
            return
        }
        for permission in Permission.allCases {
            if permission == .screenRecording && facts.screenLater { continue }
            let live = facts.live[permission] == true
            if let fresh = facts.fresh[permission], fresh != live {
                step = facts.attempted.contains(permission) ? .reopen(permission) : .restart(permission)
                return
            }
            if !live {
                if facts.attempted.contains(permission) {
                    step = .reopen(permission)
                } else {
                    step = facts.acknowledged.contains(permission) ? .repair(permission) : .permission(permission)
                }
                return
            }
        }
        step = facts.capturePending && !facts.screenLater ? .permission(.screenRecording) : .finish
    }
}
