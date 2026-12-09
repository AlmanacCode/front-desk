// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import SwiftUI

/// A screen's mark: one symbol in a small squircle, or a green check once its step is done.
struct IconBadge: View {
    let symbol: String
    var tint: Color = Ink.ink
    var done = false
    var size: CGFloat = 44

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: size * 0.27, style: .continuous)
        ZStack {
            shape.fill(done ? Ink.success.opacity(0.1) : Ink.card)
                .shadow(color: .black.opacity(done ? 0 : 0.05), radius: 1.5, y: 1)
            shape.strokeBorder(done ? Ink.success.opacity(0.3) : Ink.line)
            Image(systemName: done ? "checkmark" : symbol)
                .font(.system(size: size * 0.42, weight: done ? .bold : .medium))
                .foregroundStyle(done ? Ink.success : tint)
                .id(done)
                .transition(.scale(scale: 0.6).combined(with: .opacity))
        }
        .frame(width: size, height: size)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: done)
        .accessibilityHidden(true)
    }
}

/// A small status: a green dot and its words, as in "Chrome connected".
struct StatusDot: View {
    let text: String
    var on = true

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(on ? Ink.success : Ink.muted.opacity(0.5)).frame(width: 6, height: 6)
            Text(text).font(Ink.small).foregroundStyle(on ? Ink.ink : Ink.muted)
        }
    }
}
