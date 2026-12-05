// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI

/// The app's visual language: cool neutral surfaces, one blue accent for focus and on-states, one
/// green for what is done, and the system face throughout. Every view takes its colours from here.
enum Ink {
    static let paperColor = adaptive(light: 0xF6F6F7, dark: 0x111113)
    static let paper = Color(nsColor: paperColor)
    static let card = Color(nsColor: adaptive(light: 0xFFFFFF, dark: 0x19191C))
    static let ink = Color(nsColor: adaptive(light: 0x111113, dark: 0xF4F4F5))
    static let muted = Color(nsColor: adaptive(light: 0x6B7280, dark: 0x8E8E98))
    static let line = Color(nsColor: adaptive(light: 0xE5E7EB, dark: 0x27272A))
    static let accent = Color(nsColor: adaptive(light: 0x0071E3, dark: 0x3B82F6))
    static let success = Color(nsColor: adaptive(light: 0x16A34A, dark: 0x22C55E))
    /// The name tag an agent wears over other apps (the live view, an ask): always light, with ink
    /// that stays dark, so it reads on any window behind it.
    static let tagPaper = Color(hex: 0xFFFFFF)
    static let tagText = Color(hex: 0x111113)

    /// The hue a name wears where the agent's app icon is missing: our palette, never brand colours.
    enum Hue {
        static let clay = Color(hex: 0xE0703A)
        static let indigo = Color(hex: 0x5B6CF0)
        static let moss = Color(hex: 0x3FA35B)
        static let plum = Color(hex: 0xA855F7)
        static let ochre = Color(hex: 0xD9A21B)
        static let slate = Color(hex: 0x64748B)
    }

    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .semibold) }
    static let body = Font.system(size: 14)
    static let small = Font.system(size: 12.5)
    static let keys = Font.system(size: 12, weight: .medium, design: .monospaced)

    private static func adaptive(light: UInt32, dark: UInt32) -> NSColor {
        NSColor(name: nil) { appearance in
            appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
        }
    }
}

extension NSColor {
    convenience init(hex: UInt32) {
        self.init(
            srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(nsColor: NSColor(hex: hex))
    }
}

/// The one primary button: a solid ink rounded rectangle, high contrast in both appearances.
struct InkButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return configuration.label
            .font(.system(size: 13.5, weight: .medium))
            .foregroundStyle(Ink.paper)
            .padding(.horizontal, 18)
            .frame(height: 34)
            .background(
                shape.fill(Ink.ink.opacity(configuration.isPressed ? 0.84 : 1))
                    .shadow(color: .black.opacity(scheme == .dark ? 0 : 0.14), radius: 1.5, y: 1)
            )
            // Dark mode has no shadow to lift the button, so a hairline of light sits on its top edge.
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [.white.opacity(scheme == .dark ? 0.35 : 0.12), .clear], startPoint: .top,
                        endPoint: .center), lineWidth: 1)
            )
            .opacity(enabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
            .contentShape(shape)
    }
}

/// A bordered button for actions inside a row or a card: Copy, Connect…, Fix it.
struct SecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
        return configuration.label
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(Ink.ink)
            .padding(.horizontal, 11)
            .frame(height: 26)
            .background(
                shape.fill(configuration.isPressed ? Ink.line : Ink.card)
                    .shadow(color: .black.opacity(0.05), radius: 0.5, y: 0.5)
            )
            .overlay(shape.strokeBorder(Ink.line))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(shape)
    }
}

/// A quiet text button for second choices.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        QuietLabel(label: configuration.label, pressed: configuration.isPressed)
    }
}

private struct QuietLabel<Label: View>: View {
    let label: Label
    let pressed: Bool
    @State private var hovering = false

    var body: some View {
        label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(hovering ? Ink.ink : Ink.muted)
            .opacity(pressed ? 0.6 : 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
            .animation(.easeOut(duration: 0.12), value: hovering)
    }
}

/// The app's own icon, as macOS shows it in System Settings' lists.
struct AppIcon: View {
    let size: CGFloat

    var body: some View {
        Image(nsImage: NSApplication.shared.applicationIconImage)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
    }
}

/// A small keycap for a shortcut written inline: Settings' shortcuts, the carrying-on card.
struct MiniKeycap: View {
    let symbol: String

    var body: some View {
        Text(symbol)
            .font(.system(size: symbol.count > 1 ? 10.5 : 11.5, weight: .medium))
            .foregroundStyle(Ink.ink)
            .padding(.horizontal, 5)
            .frame(minWidth: 22, minHeight: 20)
            .background(
                RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Ink.card)
                    .shadow(color: .black.opacity(0.12), radius: 0, y: 1)
            )
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Ink.line))
    }
}

/// One key of ⌃⌘⎋, large, that lights in the accent while held.
struct Keycap: View {
    let symbol: String
    let name: String
    let lit: Bool

    var body: some View {
        VStack(spacing: 3) {
            Text(symbol).font(.system(size: 20, weight: .medium))
            Text(name).font(.system(size: 9.5, weight: .medium)).opacity(0.7)
        }
        .foregroundStyle(lit ? Color.white : Ink.ink)
        .frame(width: 62, height: 54)
        .background(
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(lit ? Ink.accent : Ink.card)
                .shadow(color: .black.opacity(lit ? 0 : 0.14), radius: 0, y: lit ? 0 : 2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(lit ? Ink.accent : Ink.line)
        )
        .offset(y: lit ? 1.5 : 0)
        .animation(.easeOut(duration: 0.1), value: lit)
    }
}

/// An on/off switch in native proportions: the accent when on, a neutral track when off. The
/// label is read by VoiceOver and not drawn.
struct InkSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(configuration.isOn ? Ink.accent : Ink.ink.opacity(0.12))
                .frame(width: 32, height: 18)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(Color.white).frame(width: 14, height: 14).padding(2)
                        .shadow(color: .black.opacity(0.2), radius: 1, y: 0.5)
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.85), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
