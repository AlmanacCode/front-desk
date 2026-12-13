// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation
import Wire

// Code mode's runner: one per session, started by the host with its socket as fd 3. It reaches the
// Mac only by asking the host, so every call from code passes the same checks as a command line.
//
// App Sandbox (its one entitlement) keeps it from files and the network, but still lets a
// sandboxed process start programs. So before it reads any code it gives that up too: with a
// process limit of zero every spawn fails, and the limit can never be raised again.
var noProcesses = rlimit(rlim_cur: 0, rlim_max: 0)
guard setrlimit(RLIMIT_NPROC, &noProcesses) == 0 else { exit(70) }

switch CommandLine.arguments.dropFirst().first {
case "--check-sandbox": exit(SandboxCheck.run())
case nil: break
default: exit(64)
}

let channel = RunnerChannel(Descriptor(3))
let script = ScriptContext(channel: channel)
while let line = channel.receive() {
    guard case .evaluate(let code) = line else { exit(70) }
    // This blocking loop has no AppKit run loop to drain temporary bridged
    // objects. Keep the JS context alive, but give each request its own pool.
    autoreleasepool {
        channel.send(.finished(ending: script.evaluate(code)))
    }
}
