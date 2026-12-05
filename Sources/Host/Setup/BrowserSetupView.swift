// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI
import Wire

/// Optional browser step in Setup: the same paper, name tag and two-frame storyboard as the macOS
/// switches, live-detecting Chromium profiles as soon as the extension loads.
struct BrowserSetupView: View {
    let setup: Setup
    @State private var opened = false
    @State private var copiedPath = false

    private var target: Setup.BrowserTarget { setup.browserTarget }

    private var spots: [NameTag.Spot] {
        [NameTag.Spot(id: "browser", label: "uses your browser", stamped: setup.browserConnected)]
    }

    var body: some View {
        VStack(spacing: 0) {
            // Once stamped there is no storyboard to show: the tag grows and the words drop a
            // little, as on the switches' last screen.
            NameTag(spots: spots, width: 268)
                .scaleEffect(setup.browserConnected ? 1.12 : 0.86, anchor: .top)
                .frame(height: setup.browserConnected ? 192 : 146, alignment: .top)
            if setup.browserConnected { Spacer(minLength: 12).frame(maxHeight: 34) }
            VStack(spacing: 8) {
                headline
                    .font(Ink.display(26))
                    .foregroundStyle(Ink.ink)
                Text(subtitle)
                    .font(Ink.body)
                    .foregroundStyle(Ink.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 500)
                    .fixedSize(horizontal: false, vertical: true)
                    .id(subtitle)
                    .transition(.opacity)
            }
            .padding(.top, 6)

            if setup.browserConnected {
                connectedProfiles.padding(.top, 18)
            } else {
                storyboard.padding(.top, 14)
            }

            actions.padding(.top, 18)
            Spacer(minLength: 0)
        }
        .animation(.easeOut(duration: 0.18), value: subtitle)
        .onChange(of: setup.browserConnected) { _, nowConnected in
            if nowConnected { NSSound(named: "Pop")?.play() }
        }
    }

    private var headline: Text {
        setup.browserConnected
            ? Text.headline("Your browser is ", italic: "ready", ".")
            : Text.headline("Let agents ", italic: "use", " your browser")
    }

    private var subtitle: String {
        if setup.browserConnected { return "Agents work in background tabs, never the one you’re in." }
        if opened { return "\(target.extensionsURL) is copied. Paste it if \(target.name) didn’t open it." }
        return "Add \(setup.appName) to \(target.name) so agents can work in background tabs."
    }

    private var connectedProfiles: some View {
        VStack(spacing: 0) {
            ForEach(Array(setup.browserProfiles.enumerated()), id: \.element.id) { index, profile in
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Ink.accent)
                    Text("\(profile.browser) · \(profile.profile)")
                        .font(Ink.body.weight(.medium))
                        .foregroundStyle(Ink.ink)
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Text(profile.fileAccessAllowed ? "\(profile.tabCount) tabs" : "Uploads need file access")
                        .font(Ink.small)
                        .foregroundStyle(Ink.muted)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .frame(height: 46)
                .overlay(alignment: .top) {
                    if index > 0 { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 40) }
                }
            }
        }
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.card))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Ink.line))
        .frame(maxWidth: 420)
    }

    /// The two things to do in the browser, drawn as they will look there.
    private var storyboard: some View {
        HStack(alignment: .top, spacing: 18) {
            StoryFrame(number: 1, caption: "Turn on Developer mode") {
                ExtensionsPageMiniature(url: target.extensionsURL)
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Ink.muted.opacity(0.6))
                .padding(.top, 52)
            StoryFrame(number: 2, caption: "Drag Extension onto the page") {
                DragExtensionMiniature()
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if setup.browserConnected {
                Button("Continue") { setup.finishBrowserStep(skipped: false) }
                    .buttonStyle(InkButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button("Add another profile…") { setup.openBrowserInstall() }
                    .buttonStyle(QuietButtonStyle())
            } else {
                Button("Open \(target.name) & Extension Folder") {
                    setup.openBrowserInstall()
                    opened = true
                }
                .buttonStyle(InkButtonStyle())
                .keyboardShortcut(.defaultAction)
                HStack(spacing: 18) {
                    Button(copiedPath ? "Folder path copied" : "Copy folder path") {
                        setup.copyExtensionPath()
                        copiedPath = true
                    }
                    .buttonStyle(QuietButtonStyle())
                    .help("For Load unpacked")
                    Button("Skip for now") { setup.finishBrowserStep(skipped: true) }
                        .buttonStyle(QuietButtonStyle())
                }
            }
        }
    }
}

/// The browser's extensions page, drawn small: its address, and the Developer mode switch circled.
private struct ExtensionsPageMiniature: View {
    let url: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(url)
                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                .foregroundStyle(Ink.muted)
                .padding(.horizontal, 9)
                .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
                .background(Capsule().fill(Ink.paper))
                .overlay(Capsule().strokeBorder(Ink.line))
            HStack(spacing: 6) {
                Text("Extensions")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Ink.ink)
                Spacer()
                Text("Developer mode")
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(Ink.ink)
                    .padding(.trailing, 4)
                Capsule()
                    .fill(Color(hex: 0x2F7CF6))
                    .frame(width: 24, height: 14)
                    .overlay(alignment: .trailing) {
                        Circle().fill(.white).frame(width: 12, height: 12).padding(.trailing, 1)
                    }
                    .overlay(Capsule().strokeBorder(Ink.accent, lineWidth: 1.5).padding(-3))
            }
            .padding(.horizontal, 2)
            HStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 5).fill(Ink.paper).frame(height: 22)
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Ink.line))
                }
            }
        }
        .padding(12)
    }
}

/// The bundled Extension folder being dragged onto the extensions page.
private struct DragExtensionMiniature: View {
    var body: some View {
        HStack(spacing: 10) {
            VStack(spacing: 4) {
                Image(systemName: "folder.fill")
                    .font(.system(size: 30))
                    .foregroundStyle(Color(hex: 0x5AA9E6))
                Text("Extension")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Ink.ink)
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Ink.muted.opacity(0.6))
            VStack(alignment: .leading, spacing: 6) {
                Text("Extensions")
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(Ink.ink)
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Ink.accent, style: StrokeStyle(lineWidth: 1.5, dash: [4, 3]))
                    .frame(height: 46)
                    .overlay(
                        Text("Drop here")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Ink.accent))
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 7).fill(Ink.paper))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Ink.line))
        }
        .padding(12)
    }
}
