// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit

// The practice app for setup's "Watch it work": a postcard, and the practice agent that writes on
// it through the `computer` command. A separate bundle with no permissions of its own, so the
// agent's first run happens somewhere harmless and Front Desk itself stays off limits.
//
//   Practice --first-name <name> --frame <x,y,width,height>
//
// Setup starts it and reads what the agent did from its standard output.

func value(after flag: String) -> String? {
    guard let index = CommandLine.arguments.firstIndex(of: flag), index + 1 < CommandLine.arguments.count else {
        return nil
    }
    return CommandLine.arguments[index + 1]
}

let numbers = value(after: "--frame")?.split(separator: ",").compactMap { Double($0) }
guard let numbers, numbers.count == 4, let bundleID = Bundle.main.bundleIdentifier else {
    FileHandle.standardError.write(Data("Practice runs from setup in Front Desk.\n".utf8))
    exit(64)
}
let recipient = value(after: "--first-name") ?? NSUserName()

let application = NSApplication.shared
// An ordinary app while the postcard is up: agents use the apps a person sees in the Dock, and the
// practice agent finds the postcard the way any agent finds any app. It never takes focus.
application.setActivationPolicy(.regular)
let postcard = Postcard(
    frame: NSRect(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]), recipient: recipient)
postcard.show()

// The CLI ships beside this app: Contents/Helpers/computer next to Contents/Helpers/Practice.app.
let computer = Bundle.main.bundleURL.deletingLastPathComponent().appending(path: "computer")
let agent = PracticeAgent(computer: computer, bundleID: bundleID, recipient: recipient, postcard: postcard)
Task { await agent.run() }
application.run()
