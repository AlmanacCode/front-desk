// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import SwiftUI

/// Hello's picture: a tiny desk where two agents' cursors, each wearing its name tag, work in two
/// windows at once. Drawn from the same tag and cursor the real product uses, on a loop.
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
        // The scene fades out and back in at the end of each loop.
        let fade = t > Self.loop - 0.6 ? (Self.loop - t) / 0.6 : min(t / 0.4, 1)
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Ink.Hue.slate.opacity(0.07))
            note(at: t)
                .offset(x: 22, y: 34)
            checklist(at: t)
                .offset(x: 128, y: 150)
            cursor("Codex", at: codexPoint(t))
            cursor("Claude", at: claudePoint(t))
        }
        .opacity(fade)
        .frame(width: 300, height: 300)
    }

    // The note Claude writes: four lines that grow one after another.

    private static let lines: [CGFloat] = [150, 128, 158, 84]

    private func lineWidth(_ index: Int, at t: Double) -> CGFloat {
        let start = 0.6 + Double(index) * 1.4
        let progress = min(max((t - start) / 1.2, 0), 1)
        return Self.lines[index] * progress
    }

    private func note(at t: Double) -> some View {
        MiniWindow(width: 196, height: 132) {
            VStack(alignment: .leading, spacing: 9) {
                ForEach(0..<Self.lines.count, id: \.self) { index in
                    Capsule().fill(Ink.ink.opacity(0.75)).frame(width: lineWidth(index, at: t), height: 4)
                }
            }
            .padding(.top, 14)
            .padding(.leading, 14)
        }
    }

    private func claudePoint(_ t: Double) -> CGPoint {
        let index = min(max(Int((t - 0.6) / 1.4), 0), Self.lines.count - 1)
        let x = 22 + 14 + lineWidth(index, at: t)
        let y = 34 + 18 + 14 + CGFloat(index) * 13
        return CGPoint(x: x, y: y)
    }

    // The checklist Codex works through: three boxes ticked in turn.

    private func ticked(_ index: Int, at t: Double) -> Bool {
        t > 2.2 + Double(index) * 1.7
    }

    private static let items: [CGFloat] = [70, 54, 82]

    private func checklist(at t: Double) -> some View {
        MiniWindow(width: 150, height: 112) {
            VStack(alignment: .leading, spacing: 11) {
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: 8) {
                        CheckBox(ticked: ticked(index, at: t))
                        Capsule().fill(Ink.muted.opacity(0.45)).frame(width: Self.items[index], height: 4)
                    }
                }
            }
            .padding(.top, 13)
            .padding(.leading, 13)
        }
    }

    private func codexPoint(_ t: Double) -> CGPoint {
        // Glides from box to box, arriving just before each tick.
        // The checklist sits at (128, 150); its boxes start 31 pt down and 21 pt in, 23 pt apart.
        let boxes: [CGPoint] = (0..<3).map { index in CGPoint(x: 149, y: 189 + 23 * CGFloat(index)) }
        let start = CGPoint(x: 250, y: 120)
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
            ArrowShape()
                .fill(Ink.tagText)
                .overlay(ArrowShape().stroke(Ink.tagPaper, lineWidth: 1.2))
                .frame(width: 11, height: 17)
                .shadow(color: .black.opacity(0.2), radius: 1.5, y: 1)
            AgentPill(name: name, size: 9.5)
                .padding(.leading, 8)
        }
        .offset(x: point.x, y: point.y)
    }
}

/// A checkbox in the agent's hue once ticked.
private struct CheckBox: View {
    let ticked: Bool

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3).fill(ticked ? Ink.Hue.indigo : Color.clear)
            RoundedRectangle(cornerRadius: 3).strokeBorder(Ink.ink.opacity(0.5), lineWidth: 1.2)
            Image(systemName: "checkmark")
                .font(.system(size: 7, weight: .heavy))
                .foregroundStyle(Color.white)
                .opacity(ticked ? 1 : 0)
        }
        .frame(width: 12, height: 12)
    }
}

/// A small window: a title bar with three dots, and content.
private struct MiniWindow<Content: View>: View {
    let width: CGFloat
    let height: CGFloat
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(Ink.line).frame(width: 6, height: 6) }
            }
            .padding(.leading, 8)
            .frame(height: 18)
            Rectangle().fill(Ink.line).frame(height: 1)
            content()
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Ink.card))
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Ink.line))
        .shadow(color: .black.opacity(0.06), radius: 6, y: 3)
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
