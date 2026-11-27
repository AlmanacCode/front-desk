// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI

/// The paper name tag that collects a stamp for each switch, hanging from its lanyard.
struct NameTag: View {
    struct Spot: Identifiable, Equatable {
        let id: String
        let label: String
        let stamped: Bool
    }

    let spots: [Spot]
    var width: CGFloat = 330

    var body: some View {
        VStack(spacing: 0) {
            Lanyard()
            ZStack(alignment: .top) {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Ink.tagPaper)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(
                            Color.black.opacity(0.07), lineWidth: 1)
                    )
                    .shadow(color: .black.opacity(0.10), radius: 14, y: 8)
                VStack(spacing: 0) {
                    Capsule().fill(Color(hex: 0xE3DED3)).frame(width: 46, height: 9).padding(.top, 11)
                    Rectangle().fill(Color(hex: 0x8C264C)).frame(height: 5).padding(.top, 10)
                    HStack(spacing: 14) {
                        ForEach(Array(spots.enumerated()), id: \.element.id) { index, spot in
                            StampSpot(spot: spot, tilt: index.isMultiple(of: 2) ? -5 : 4)
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 20)
                }
                Clip().offset(y: -12)
            }
            .frame(width: width)
            .fixedSize(horizontal: false, vertical: true)
        }
        .rotationEffect(.degrees(-1.5), anchor: .top)
    }
}

/// One place for a stamp: a dashed outline until the switch is on, then the stamp lands.
struct StampSpot: View {
    let spot: NameTag.Spot
    let tilt: Double

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .strokeBorder(Color(hex: 0xD9D3C7), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                .overlay(
                    Text(spot.label.uppercased())
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(1.1)
                        .foregroundStyle(Color(hex: 0xB9B2A5))
                )
                .opacity(spot.stamped ? 0 : 1)
            if spot.stamped {
                Stamp(text: spot.label, tilt: tilt, size: 9.5)
                    .transition(.stampLanding)
            }
        }
        .frame(height: 56)
        .frame(maxWidth: .infinity)
        .animation(.spring(response: 0.32, dampingFraction: 0.55), value: spot.stamped)
    }
}

/// A rubber stamp in wine: a double border, uneven ink, a little off true.
struct Stamp: View {
    let text: String
    var tilt: Double = -5
    var size: CGFloat = 11

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: size, weight: .heavy))
            .tracking(size * 0.1)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(Color(hex: 0x8C264C))
            .padding(.horizontal, size * 1.1)
            .padding(.vertical, size * 0.75)
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.45).strokeBorder(Color(hex: 0x8C264C), lineWidth: size * 0.2)
            )
            .overlay(
                RoundedRectangle(cornerRadius: size * 0.3)
                    .strokeBorder(Color(hex: 0x8C264C), lineWidth: size * 0.07)
                    .padding(size * 0.32)
            )
            .mask(InkGrain())
            .rotationEffect(.degrees(tilt))
    }
}

/// The unevenness of real stamp ink: a fixed speckle, so every stamp looks pressed, not printed.
struct InkGrain: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
            var seed: UInt64 = 0x9E37_79B9_7F4A_7C15
            for _ in 0..<Int(size.width * size.height / 26) {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let x = CGFloat(seed >> 33 % 10_000) / 10_000 * size.width
                let y = CGFloat((seed >> 13) % 10_000) / 10_000 * size.height
                let r = CGFloat((seed >> 50) % 3) * 0.5 + 0.5
                context.blendMode = .destinationOut
                context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: r, height: r)), with: .color(.black))
            }
        }
    }
}

extension AnyTransition {
    /// A stamp comes down from above the paper, lands with a small press and settles.
    static var stampLanding: AnyTransition {
        .asymmetric(insertion: .scale(scale: 1.7).combined(with: .opacity), removal: .opacity)
    }
}

/// The steel clip that holds the tag to its lanyard.
struct Clip: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous)
            .fill(
                LinearGradient(
                    colors: [Color(hex: 0xF2F0EC), Color(hex: 0xBAB5AD), Color(hex: 0x908B83)], startPoint: .leading,
                    endPoint: .trailing)
            )
            .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(Color.black.opacity(0.18)))
            .frame(width: 34, height: 26)
            .shadow(color: .black.opacity(0.18), radius: 2, y: 1)
    }
}

/// The woven strap the tag hangs from, coming down from the top of the window.
struct Lanyard: View {
    var body: some View {
        ZStack {
            Rectangle().fill(Color(hex: 0x1E1A1C))
            HStack {
                DashedLine()
                Spacer()
                DashedLine()
            }
            .padding(.horizontal, 4)
        }
        .frame(width: 26, height: 34)
    }
}

private struct DashedLine: View {
    var body: some View {
        GeometryReader { geometry in
            Path { path in
                path.move(to: .zero)
                path.addLine(to: CGPoint(x: 0, y: geometry.size.height))
            }
            .stroke(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 2.5]))
        }
        .frame(width: 1)
    }
}

/// The tag an agent wears: an ink pill, paper text, and the agent's mark (its app's icon).
struct AgentPill: View {
    let name: String
    var size: CGFloat = 11

    var body: some View {
        AgentBadge(name: name, size: (size * 1.35).rounded(), font: .system(size: size, weight: .semibold))
            .foregroundStyle(Ink.paper)
            .padding(.horizontal, size * 0.7)
            .padding(.vertical, size * 0.32)
            // Ink on paper in light mode; in dark mode the tag flips to paper on ink.
            .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Ink.ink))
    }
}

/// An agent's name tag on the last screen: a clean paper tag hanging on a thin cord from the top
/// edge, the agent's icon large and its name in the serif, all the same width. It drops in and
/// swings to rest (never more than 3°), then a small "Ready" stamp lands on it.
struct HangingTag: View {
    let name: String
    /// Where it comes to rest; small and alternating, so the row looks hung by hand.
    let tilt: Double
    let stamped: Bool
    @State private var swing: Double = 3

    static let width: CGFloat = 150
    static let cord: CGFloat = 26
    static let height: CGFloat = cord + 122
    static let tilts: [Double] = [-1.6, 1.2, -0.8, 1.6]

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Ink.muted.opacity(0.55)).frame(width: 1.2, height: Self.cord - 6)
            Capsule().fill(Ink.muted.opacity(0.8)).frame(width: 14, height: 6)
            VStack(spacing: 9) {
                AgentMark(name: name, size: 40)
                Text(name)
                    .font(Ink.display(17))
                    .foregroundStyle(Ink.tagText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.top, 16)
            .padding(.bottom, 18)
            .frame(width: Self.width)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.tagPaper)
                    .shadow(color: .black.opacity(0.12), radius: 10, y: 5)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.black.opacity(0.07))
            )
            .overlay(alignment: .topTrailing) {
                if stamped {
                    Stamp(text: "Ready", tilt: 8, size: 7)
                        .padding(.trailing, 7)
                        .padding(.top, 8)
                        .transition(.stampLanding)
                }
            }
            .animation(.spring(response: 0.32, dampingFraction: 0.6), value: stamped)
        }
        .rotationEffect(.degrees(swing), anchor: .top)
        .onAppear {
            guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                swing = tilt
                return
            }
            withAnimation(.spring(response: 0.9, dampingFraction: 0.45)) { swing = tilt }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(stamped ? "\(name), ready" : name)
    }
}

/// One key of ⌃⌘⎋, drawn as a keycap that lights in wine while held.
struct Keycap: View {
    let symbol: String
    let name: String
    let lit: Bool

    var body: some View {
        VStack(spacing: 3) {
            Text(symbol).font(.system(size: 22, weight: .medium))
            Text(name).font(.system(size: 9.5, weight: .medium)).opacity(0.7)
        }
        .foregroundStyle(lit ? Ink.paper : Ink.ink)
        .frame(width: 66, height: 58)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(lit ? Ink.accent : Ink.card)
                .shadow(color: .black.opacity(lit ? 0 : 0.16), radius: 0, y: lit ? 0 : 2.5)
        )
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Ink.line))
        .offset(y: lit ? 2 : 0)
        .animation(.easeOut(duration: 0.1), value: lit)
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
