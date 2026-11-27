// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI

/// Setup's visual language: paper and ink, one wine accent for identity moments, and the agent
/// hues used only for a name tag's dot. The token names match Almanac's, so moving in later is a
/// token swap.
enum Ink {
    static let paper = adaptive(light: 0xFBFAF7, dark: 0x161514)
    static let card = adaptive(light: 0xFFFFFF, dark: 0x1F1E1C)
    static let ink = adaptive(light: 0x1C1C1C, dark: 0xEDEBE6)
    static let muted = adaptive(light: 0x6E6A63, dark: 0xA29D94)
    static let line = adaptive(light: 0xE8E4DC, dark: 0x302D29)
    static let accent = adaptive(light: 0x8C264C, dark: 0xDD93A8)
    /// The name tag's own paper: always light, as a printed tag is, with ink that stays dark.
    static let tagPaper = Color(hex: 0xFBFAF7)
    static let tagText = Color(hex: 0x1C1C1C)

    enum Hue {
        static let clay = Color(hex: 0xC2673F)
        static let indigo = Color(hex: 0x4B55A8)
        static let moss = Color(hex: 0x5E7A3A)
        static let plum = Color(hex: 0x7D4B7A)
        static let ochre = Color(hex: 0xB8862B)
        static let slate = Color(hex: 0x56636E)
    }

    /// The display face: New York, Apple's system serif.
    static func display(_ size: CGFloat) -> Font { .system(size: size, weight: .regular, design: .serif) }
    static let body = Font.system(size: 15)
    static let small = Font.system(size: 13)
    static let keys = Font.system(size: 13, weight: .medium, design: .monospaced)

    private static func adaptive(light: UInt32, dark: UInt32) -> Color {
        Color(
            nsColor: NSColor(name: nil) { appearance in
                appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? NSColor(hex: dark) : NSColor(hex: light)
            })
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

/// The one primary button: an ink capsule. Pressing it settles it a little, as paper does.
struct InkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(Ink.paper)
            .padding(.horizontal, 20)
            .frame(height: 34)
            .background(Capsule().fill(Ink.ink.opacity(configuration.isPressed ? 0.82 : 1)))
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
            .contentShape(Capsule())
    }
}

/// A quiet text button for second choices.
struct QuietButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(Ink.muted.opacity(configuration.isPressed ? 0.6 : 1))
            .contentShape(Rectangle())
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

extension Text {
    /// A headline in the display face with one italic word: "Let your agents *use* your Mac."
    static func headline(_ before: String, italic: String, _ after: String) -> Text {
        Text(before) + Text(italic).italic() + Text(after)
    }
}

/// A small keycap for a shortcut written inline: Settings' Stop row, the carrying-on card.
struct MiniKeycap: View {
    let symbol: String

    var body: some View {
        Text(symbol)
            .font(.system(size: symbol.count > 1 ? 10.5 : 12, weight: .medium))
            .foregroundStyle(Ink.ink)
            .padding(.horizontal, 6)
            .frame(minWidth: 24, minHeight: 22)
            .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Ink.paper))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Ink.line))
    }
}

/// An on/off switch in the app's own ink: wine when on, a hairline track when off. The label is
/// read by VoiceOver and not drawn.
struct InkSwitch: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(configuration.isOn ? Ink.accent : Ink.line)
                .frame(width: 30, height: 18)
                .overlay(alignment: configuration.isOn ? .trailing : .leading) {
                    Circle().fill(Color.white).frame(width: 14, height: 14).padding(2)
                        .shadow(color: .black.opacity(0.15), radius: 1, y: 0.5)
                }
                .animation(.spring(response: 0.25, dampingFraction: 0.8), value: configuration.isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}
