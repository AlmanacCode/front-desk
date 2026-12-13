// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI
import Wire

/// Optional browser step in Setup: the same page and two-frame storyboard as the macOS switches,
/// live-detecting Chromium profiles as soon as the extension loads.
struct BrowserSetupView: View {
    let setup: Setup
    @State private var opened = false
    @State private var profiles: [ChromeProfile] = []
    @State private var selectedID: String?
    @State private var missing = false

    private var selected: ChromeProfile? { profiles.first { $0.id == selectedID } }
    @State private var copiedPath = false

    private var target: Setup.BrowserTarget { setup.browserTarget }

    var body: some View {
        StepPage(step: .browser) {
            VStack(spacing: 0) {
                if setup.browserConnected { Spacer(minLength: 0) }
                IconBadge(symbol: "globe", tint: Ink.accent, done: setup.browserConnected)
                    .padding(.top, setup.browserConnected ? 0 : 18)
                VStack(spacing: 6) {
                    Text(setup.browserConnected ? "Browser connected" : "Connect your browser")
                        .font(Ink.display(22))
                        .tracking(-0.4)
                        .foregroundStyle(Ink.ink)
                    Text(subtitle)
                        .font(Ink.body)
                        .foregroundStyle(Ink.muted)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 480)
                        .fixedSize(horizontal: false, vertical: true)
                        .id(subtitle)
                        .transition(.opacity)
                }
                .padding(.top, 14)
                if setup.browserConnected {
                    connectedProfiles.padding(.top, 20)
                } else {
                    storyboard.padding(.top, 22)
                }
                actions.padding(.top, 22)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 32)
        }
        .task {
            guard target.bundleID == "com.google.Chrome" else { return }
            profiles = await ChromeProfile.choices()
            selectedID = profiles.first?.id
        }
        .task(id: selectedID) {
            let profile = selected
            missing = false
            opened = false
            let absent = await profile?.needsSetup() ?? false
            if !Task.isCancelled { missing = absent }
        }
        .animation(.easeOut(duration: 0.18), value: subtitle)
        .onChange(of: setup.browserConnected) { _, nowConnected in
            if nowConnected { NSSound(named: "Pop")?.play() }
        }
    }

    private var subtitle: String {
        if opened, selected != nil {
            return "Drop the Extension folder onto the extensions page in the selected profile."
        }
        if missing { return "Add Front Desk to this Chrome profile to work in its tabs." }
        if setup.browserConnected {
            return "Agents can work in background tabs. Click the extension in each profile to name it."
        }
        if opened { return "\(target.extensionsURL) is copied. Paste it if \(target.name) didn’t open it." }
        return "Add \(setup.appName) to \(target.name) so agents can work in background tabs."
    }

    private var connectedProfiles: some View {
        VStack(spacing: 0) {
            ForEach(Array(setup.browserProfiles.enumerated()), id: \.element.id) { index, profile in
                HStack(spacing: 10) {
                    Circle().fill(Ink.success).frame(width: 7, height: 7)
                    Text("\(profile.browser) · \(profile.profile)")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(Ink.ink)
                        .lineLimit(1)
                    Spacer(minLength: 12)
                    Text(profile.uploads == .ready ? "\(profile.tabCount) tabs" : profile.uploads.description)
                        .font(Ink.small)
                        .foregroundStyle(Ink.muted)
                        .lineLimit(1)
                }
                .padding(.horizontal, 16)
                .frame(height: 44)
                .overlay(alignment: .top) {
                    if index > 0 { Rectangle().fill(Ink.line).frame(height: 1).padding(.leading, 33) }
                }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Ink.card)
                .shadow(color: .black.opacity(0.05), radius: 2, y: 1)
        )
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Ink.line))
        .frame(maxWidth: 380)
    }

    /// The two things to do in the browser, drawn as they will look there.
    private var storyboard: some View {
        HStack(alignment: .top, spacing: 18) {
            StoryFrame(number: 1, caption: "Turn on Developer mode") {
                ExtensionsPageMiniature(url: target.extensionsURL)
            }
            Image(systemName: "chevron.right")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Ink.muted.opacity(0.5))
                .padding(.top, 48)
            StoryFrame(number: 2, caption: "Drag Extension onto the page") {
                DragExtensionMiniature()
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 10) {
            if !profiles.isEmpty {
                Picker("Chrome profile", selection: $selectedID) {
                    ForEach(profiles) { profile in
                        Text(profile.name == profile.id ? profile.name : "\(profile.name) · \(profile.id)")
                            .tag(Optional(profile.id))
                    }
                }
                .frame(maxWidth: 340)
            }
            if setup.browserConnected {
                Button("Continue") { setup.finishBrowserStep(skipped: false) }
                    .buttonStyle(InkButtonStyle())
                    .keyboardShortcut(.defaultAction)
                Button(selected == nil ? "Add another profile…" : "Open selected profile & Extension folder") {
                    opened = setup.openBrowserInstall(profile: selected)
                }
                .buttonStyle(QuietButtonStyle())
            } else {
                Button("Open \(target.name) & Extension Folder") {
                    opened = setup.openBrowserInstall(profile: selected)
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
                    .fill(Ink.accent)
                    .frame(width: 24, height: 14)
                    .overlay(alignment: .trailing) {
                        Circle().fill(.white).frame(width: 12, height: 12).padding(.trailing, 1)
                    }
                    .overlay(FocusRing(cornerRadius: 10))
            }
            .padding(.horizontal, 2)
            HStack(spacing: 6) {
                ForEach(0..<2, id: \.self) { _ in
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Ink.paper).frame(height: 22)
                        .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Ink.line))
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
                    .foregroundStyle(Ink.accent.opacity(0.85))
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
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(Ink.accent.opacity(0.06))
                    .overlay(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Ink.accent, style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    )
                    .frame(height: 46)
                    .overlay(
                        Text("Drop here")
                            .font(.system(size: 9.5, weight: .medium))
                            .foregroundStyle(Ink.accent))
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(Ink.paper))
            .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Ink.line))
        }
        .padding(12)
    }
}
