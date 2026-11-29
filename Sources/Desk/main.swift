// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

// The agent desk's display holder: `agent-desk <slot>`. It holds one desk display for as long as it
// runs, reports on standard output, and exits when its standard input closes. Front Desk starts
// one per desk display, in development builds with the agent desk turned on.

import Darwin

guard let argument = CommandLine.arguments.dropFirst().first, let slot = Int(argument), slot >= 0 else { exit(64) }
await DisplayHold(slot: slot).run()
