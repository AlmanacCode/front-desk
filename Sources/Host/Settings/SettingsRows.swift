// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import SwiftUI

/// A titled group of rows on a white card, with an optional quiet action beside the title, as in
/// macOS's own Settings.
struct SettingsSection<Rows: View>: View {
    let title: String
    var action: SectionAction?
    @ViewBuilder let rows: Rows

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .firstTextBaseline) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Ink.muted)
                Spacer()
                if let action {
                    Button(action.title, action: action.run)
                        .buttonStyle(QuietButtonStyle())
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 4)
            // Every row draws a hairline above itself; the card's top edge hides the first one, so
            // hairlines sit only between rows.
            VStack(alignment: .leading, spacing: 0) { rows }
                .padding(.top, -1)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.card)
                        .shadow(color: .black.opacity(0.04), radius: 1.5, y: 1)
                )
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Ink.line))
        }
    }
}

/// A quiet action beside a section's title, such as Refresh.
struct SectionAction {
    let title: String
    let run: @MainActor () -> Void
}

/// One row of a section, with a hairline above it that its section hides on the first row.
struct SettingsRow<Content: View>: View {
    var indent = false
    @ViewBuilder let content: Content

    var body: some View {
        HStack(alignment: .center, spacing: 12) { content }
            .padding(.leading, indent ? 28 : 14)
            .padding(.trailing, 14)
            .padding(.vertical, indent ? 6 : 9)
            .frame(maxWidth: .infinity, minHeight: indent ? 32 : 42, alignment: .leading)
            .overlay(alignment: .top) { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 14) }
    }
}

/// A row's words: its name, and an optional line under it.
struct RowLabel: View {
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 13)).foregroundStyle(Ink.ink)
            if let detail {
                Text(detail)
                    .font(.system(size: 11.5))
                    .foregroundStyle(Ink.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// A path setup wrote, selectable so it can be copied.
struct SettingsPath: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(Ink.muted)
            .lineLimit(1)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }
}

/// A shortcut, drawn as its keys.
struct Shortcut: View {
    let keys: [String]

    var body: some View {
        HStack(spacing: 3) { ForEach(keys, id: \.self) { MiniKeycap(symbol: $0) } }
    }
}
