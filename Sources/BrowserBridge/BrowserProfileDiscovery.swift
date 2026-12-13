// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Darwin
import Foundation

/// Native messaging identifies the browser process. Only the extension knows which profile
/// is connecting. The browser's last-used profile can belong to an entirely different person.
enum BrowserProfileDiscovery {
    static func browser() -> String {
        let pid = getppid()
        var buf = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(pid, &buf, UInt32(buf.count))
        guard length > 0 else { return "Chromium" }
        let path = String(decoding: buf.prefix(Int(length)).map { UInt8(bitPattern: $0) }, as: UTF8.self)
        let names = [
            ("Google Chrome Canary", "Chrome Canary"), ("Google Chrome Beta", "Chrome Beta"),
            ("Google Chrome", "Chrome"), ("Brave Browser", "Brave"), ("Microsoft Edge", "Edge"),
            ("Arc", "Arc"), ("Vivaldi", "Vivaldi"),
        ]
        return names.first { path.contains($0.0) }?.1 ?? "Chromium"
    }
}
