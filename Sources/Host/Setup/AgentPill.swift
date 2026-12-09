// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import SwiftUI

/// The tag an agent wears: a flat ink pill with paper text and the agent's mark (its app's icon).
struct AgentPill: View {
    let name: String
    var size: CGFloat = 11

    var body: some View {
        AgentBadge(name: name, size: (size * 1.35).rounded(), font: .system(size: size, weight: .medium))
            .foregroundStyle(Ink.paper)
            .padding(.leading, size * 0.45)
            .padding(.trailing, size * 0.7)
            .padding(.vertical, size * 0.3)
            // Ink on paper in light mode; in dark mode the pill flips to paper on ink.
            .background(RoundedRectangle(cornerRadius: size * 0.5, style: .continuous).fill(Ink.ink))
    }
}

/// The agent hue a name wears: our palette, never brand colours.
enum AgentHue {
    static func of(_ name: String) -> Color {
        switch name {
        case "Claude Code", "Claude": Ink.Hue.clay
        case "Codex": Ink.Hue.indigo
        case "Gemini", "Gemini CLI": Ink.Hue.moss
        case "Practice": Ink.Hue.ochre
        default: [Ink.Hue.plum, Ink.Hue.ochre, Ink.Hue.slate][name.unicodeScalars.reduce(0) { $0 + Int($1.value) } % 3]
        }
    }
}
