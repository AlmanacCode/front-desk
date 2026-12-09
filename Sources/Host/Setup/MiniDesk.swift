// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import SwiftUI

/// Hello's picture: a tiny desk where two agents' cursors, each wearing its name pill, work in two
/// windows at once. Drawn from the same pill and cursor the real product uses, on a loop.
struct MiniDesk: View {
    /// One loop of the scene, in seconds.
    private static let loop = 9.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(paused: reduceMotion)) { context in
            let now = context.date.timeIntervalSinceReferenceDate
            let t = reduceMotion ? 6 : now.truncatingRemainder(dividingBy: Self.loop)
            scene(at: t)
        }
    }

    private func scene(at t: Double) -> some View {
        // The windows' contents fade out and back in at the end of each loop; the desk stays.
        let fade = t > Self.loop - 0.6 ? (Self.loop - t) / 0.6 : min(t / 0.4, 1)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Ink.ink.opacity(0.035))
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Ink.line)
            ZStack(alignment: .topLeading) {
                note(at: t)
                    .offset(x: 18, y: 30)
                checklist(at: t)
                    .offset(x: 112, y: 136)
                cursor("Codex", at: codexPoint(t))
                cursor("Claude", at: claudePoint(t))
            }
            .opacity(fade)
        }
        .frame(width: 280, height: 280)
    }

    // The note Claude writes: four lines that grow one after another.

    private static let lines: [CGFloat] = [146, 124, 154, 82]

    private func lineWidth(_ index: Int, at t: Double) -> CGFloat {
        let start = 0.6 + Double(index) * 1.4
        let progress = min(max((t - start) / 1.2, 0), 1)
        return Self.lines[index] * progress
    }

    private func note(at t: Double) -> some View {
        MiniWindow(width: 190, height: 128) {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(0..<Self.lines.count, id: \.self) { index in
                    Capsule().fill(Ink.ink.opacity(0.7)).frame(width: lineWidth(index, at: t), height: 4)
                }
            }
            .padding(.top, 14)
            .padding(.leading, 14)
        }
    }

    private func claudePoint(_ t: Double) -> CGPoint {
        let index = min(max(Int((t - 0.6) / 1.4), 0), Self.lines.count - 1)
        let x = 18 + 14 + lineWidth(index, at: t)
        let y = 30 + 22 + 14 + CGFloat(index) * 13
        return CGPoint(x: x, y: y)
    }

    // The checklist Codex works through: three boxes ticked in turn.

    private func ticked(_ index: Int, at t: Double) -> Bool {
        t > 2.2 + Double(index) * 1.7
    }

    private static let items: [CGFloat] = [70, 54, 82]

    private func checklist(at t: Double) -> some View {
        MiniWindow(width: 148, height: 112) {
            VStack(alignment: .leading, spacing: 11) {
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: 8) {
                        CheckBox(ticked: ticked(index, at: t))
                        Capsule().fill(Ink.muted.opacity(0.4)).frame(width: Self.items[index], height: 4)
                    }
                }
            }
            .padding(.top, 13)
            .padding(.leading, 13)
        }
    }

    private func codexPoint(_ t: Double) -> CGPoint {
        // Glides from box to box, arriving just before each tick.
        // The checklist sits at (112, 136); its boxes start 42 pt down and 21 pt in, 23 pt apart.
        let boxes: [CGPoint] = (0..<3).map { index in CGPoint(x: 133, y: 178 + 23 * CGFloat(index)) }
        let start = CGPoint(x: 232, y: 108)
        var from = start
        for (index, box) in boxes.enumerated() {
            let arrive = 2.2 + Double(index) * 1.7
            let leave = arrive - 0.9
            if t < leave { return from }
            if t < arrive {
                let p = (t - leave) / 0.9
                let eased = p * p * (3 - 2 * p)
                return CGPoint(x: from.x + (box.x - from.x) * eased, y: from.y + (box.y - from.y) * eased)
            }
            from = box
        }
        return from
    }

    private func cursor(_ name: String, at point: CGPoint) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            // The macOS pointer: black with a white edge, in either appearance.
            ArrowShape()
                .fill(Ink.tagText)
                .overlay(ArrowShape().stroke(Ink.tagPaper, lineWidth: 1.2))
                .frame(width: 11, height: 17)
                .shadow(color: .black.opacity(0.25), radius: 1.5, y: 1)
            AgentPill(name: name, size: 9.5)
                .shadow(color: .black.opacity(0.12), radius: 3, y: 1.5)
                .padding(.leading, 8)
        }
        .offset(x: point.x, y: point.y)
    }
}

/// A checkbox filled with the accent once ticked.
private struct CheckBox: View {
    let ticked: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3.5, style: .continuous).fill(ticked ? Ink.accent : Ink.card)
            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                .strokeBorder(ticked ? Ink.accent : Ink.muted.opacity(0.5), lineWidth: 1)
            Image(systemName: "checkmark")
                .font(.system(size: 7, weight: .heavy))
                .foregroundStyle(Color.white)
                .opacity(ticked ? 1 : 0)
        }
        .frame(width: 12, height: 12)
    }
}

/// A window's close, minimise and zoom buttons, in macOS's own colours.
private let trafficLights: [Color] = [Color(hex: 0xFF5F57), Color(hex: 0xFEBC2E), Color(hex: 0x28C840)]

/// A small macOS window: a title bar with its traffic lights, and content.
private struct MiniWindow<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { index in
                    Circle().fill(trafficLights[index]).frame(width: 6.5, height: 6.5)
                }
            }
            .padding(.leading, 9)
            .frame(height: 22)
            content()
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Ink.card))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Ink.line))
        .shadow(color: .black.opacity(0.08), radius: 10, y: 4)
    }
}

/// The arrow pointer, its tip at the top left of the frame.
struct ArrowShape: Shape {
    func path(in rect: CGRect) -> Path {
        let points: [CGPoint] = [
            CGPoint(x: 0, y: 0), CGPoint(x: 0, y: 16.2), CGPoint(x: 3.9, y: 12.6), CGPoint(x: 6.6, y: 18.9),
            CGPoint(x: 9.3, y: 17.8), CGPoint(x: 6.7, y: 11.6), CGPoint(x: 11.8, y: 11.6),
        ]
        let scale = min(rect.width / 11.8, rect.height / 18.9)
        var path = Path()
        path.addLines(points.map { CGPoint(x: rect.minX + $0.x * scale, y: rect.minY + $0.y * scale) })
        path.closeSubpath()
        return path
    }
}
