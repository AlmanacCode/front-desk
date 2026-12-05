// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import Core
import SwiftUI
import Wire

/// What macOS is about to show, drawn small: its prompt, then the row in System Settings. Setup
/// shows these before macOS shows the real ones, so nothing on screen is a surprise.
struct Storyboard: View {
    let permission: Permission
    let appName: String
    /// Which frame is happening now: 0 the prompt, 1 the switch. Nil while announcing.
    let now: Int?

    var body: some View {
        HStack(alignment: .top, spacing: 18) {
            frame(1, caption: "Click “Open System Settings”", active: now == 0) {
                PromptMiniature(permission: permission, appName: appName)
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Ink.muted.opacity(0.6))
                .padding(.top, 52)
            frame(2, caption: "Turn on \(appName)", active: now == 1) {
                SettingsRowMiniature(permission: permission, appName: appName)
            }
        }
    }

    private func frame(
        _ number: Int, caption: String, active: Bool, @ViewBuilder content: () -> some View
    ) -> some View {
        StoryFrame(number: number, caption: caption, active: active, content: content)
    }
}

/// One frame of a storyboard: a small drawing of what's coming, and its numbered caption. Setup's
/// switches and its browser step share it, so every storyboard reads the same.
struct StoryFrame<Content: View>: View {
    let number: Int
    let caption: String
    var active = false
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 10) {
            content
                .frame(width: 236, height: 108)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.card)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(active ? Ink.accent : Ink.line, lineWidth: active ? 1.5 : 1)
                )
            HStack(spacing: 6) {
                Text("\(number)")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(Ink.paper)
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(active ? Ink.accent : Ink.muted.opacity(0.7)))
                Text(caption)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(active ? Ink.ink : Ink.muted)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
    }
}

/// macOS's own prompt for a switch, at a glance: the words it uses and the button to click.
struct PromptMiniature: View {
    let permission: Permission
    let appName: String

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                AppIcon(size: 24)
                Text(words)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Ink.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                Spacer()
                Text("Deny")
                    .padding(.horizontal, 8).frame(height: 17)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Ink.line))
                Text("Open System Settings")
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8).frame(height: 17)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color(hex: 0x2F7CF6)))
                    .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Ink.accent, lineWidth: 1.5).padding(-3))
            }
            .font(.system(size: 8.5, weight: .medium))
            .foregroundStyle(Ink.ink)
        }
        .padding(12)
    }

    private var words: String {
        switch permission {
        case .accessibility: "“\(appName)” would like to control this computer using accessibility features."
        case .screenRecording: "“\(appName)” would like to record this computer’s screen and audio."
        }
    }
}

/// The row in System Settings' list, with its switch turning on over and over.
struct SettingsRowMiniature: View {
    let permission: Permission
    let appName: String
    @State private var on = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(SystemSettings.paneName(permission))
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(Ink.ink)
            VStack(spacing: 0) {
                row(icon: AnyView(AppIcon(size: 18)), name: appName, on: on, highlighted: true)
                Divider().opacity(0.5)
                row(
                    icon: AnyView(RoundedRectangle(cornerRadius: 4).fill(Ink.line).frame(width: 18, height: 18)),
                    name: "Another app", on: true, highlighted: false)
            }
            .background(RoundedRectangle(cornerRadius: 7).fill(Ink.paper))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.line))
        }
        .padding(12)
        .task {
            while !Task.isCancelled {
                withAnimation(.easeInOut(duration: 0.3)) { on.toggle() }
                do {
                    try await Task.sleep(for: on ? Timing.setupAnnounce : Timing.setupStampHold)
                } catch {
                    return
                }
            }
        }
    }

    private func row(icon: AnyView, name: String, on: Bool, highlighted: Bool) -> some View {
        HStack(spacing: 7) {
            icon
            Text(name).font(.system(size: 10, weight: highlighted ? .semibold : .regular))
                .foregroundStyle(highlighted ? Ink.ink : Ink.muted)
            Spacer()
            Capsule()
                .fill(on ? Color(hex: 0x2F7CF6) : Ink.line)
                .frame(width: 24, height: 14)
                .overlay(
                    Circle().fill(.white).shadow(color: .black.opacity(0.2), radius: 0.5, y: 0.5)
                        .frame(width: 12, height: 12)
                        .offset(x: on ? 5 : -5)
                )
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
    }
}
