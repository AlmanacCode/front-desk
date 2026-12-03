// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import SwiftUI
import Wire

/// Optional browser step in Setup: same paper, lanyard stamp, and drawn two-step storyboard as the
/// macOS switches, live-detecting Chrome profiles as soon as the extension loads.
struct BrowserSetupView: View {
    let setup: Setup
    @State private var copied = false

    private var spots: [NameTag.Spot] {
        [NameTag.Spot(id: "browser", label: "uses your browser", stamped: setup.browserConnected)]
    }

    var body: some View {
        VStack(spacing: 0) {
            NameTag(spots: spots, width: 268)
                .scaleEffect(0.86, anchor: .top)
                .frame(height: 148, alignment: .top)
            VStack(spacing: 8) {
                headline
                    .font(Ink.display(26))
                    .foregroundStyle(Ink.ink)
                Text(subtitle)
                    .font(Ink.body)
                    .foregroundStyle(Ink.muted)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 460)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.top, 10)

            if setup.browserConnected {
                connectedProfiles.padding(.top, 18)
            } else {
                browserStoryboard.padding(.top, 16)
            }

            actions.padding(.top, 18)
            Spacer(minLength: 0)
        }
        .padding(.top, 0)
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
        if setup.browserConnected {
            return "Agents work in background tabs across your profiles, with one Stop shortcut."
        }
        return "Add Front Desk to Chrome so agents can work in background tabs across all your profiles."
    }

    private var connectedProfiles: some View {
        VStack(spacing: 8) {
            ForEach(setup.browserProfiles, id: \.id) { profile in
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.system(size: 13))
                        .foregroundStyle(Ink.accent)
                    Text("\(profile.browser) — \(profile.profile)")
                        .font(Ink.small.weight(.medium))
                        .foregroundStyle(Ink.ink)
                    Spacer()
                    Text(
                        profile.fileAccessAllowed
                            ? "\(profile.tabCount) tabs · uploads ready"
                            : "\(profile.tabCount) tabs · turn on file URLs for uploads"
                    )
                    .font(.system(size: 11.5))
                    .foregroundStyle(Ink.muted)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Ink.card)
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Ink.line, lineWidth: 1))
                )
            }
        }
        .frame(maxWidth: 460)
    }

    private var browserStoryboard: some View {
        HStack(spacing: 14) {
            stepCard(number: "1", caption: "Turn on Developer mode") {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("chrome://extensions")
                            .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(Ink.muted)
                        Spacer()
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Ink.paper))
                    HStack {
                        Text("Developer mode")
                            .font(.system(size: 11.5, weight: .semibold))
                            .foregroundStyle(Ink.ink)
                        Spacer()
                        Capsule()
                            .fill(Ink.accent)
                            .frame(width: 28, height: 16)
                            .overlay(
                                Circle().fill(Color.white).frame(width: 12, height: 12).padding(.trailing, 2),
                                alignment: .trailing)
                    }
                }
                .padding(12)
            }
            Image(systemName: "arrow.right")
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Ink.muted)
            stepCard(number: "2", caption: "Drag Extension into Chrome") {
                VStack(spacing: 8) {
                    HStack(spacing: 8) {
                        AppIcon(size: 24)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Extension")
                                .font(.system(size: 11.5, weight: .semibold))
                                .foregroundStyle(Ink.ink)
                            Text("Drop onto Chrome")
                                .font(.system(size: 10.5))
                                .foregroundStyle(Ink.muted)
                        }
                        Spacer()
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .strokeBorder(Ink.accent.opacity(0.6), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    )
                }
                .padding(12)
            }
        }
        .frame(maxWidth: 540)
    }

    private func stepCard<Content: View>(
        number: String, caption: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Ink.card)
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Ink.line, lineWidth: 1))
                content()
            }
            .frame(width: 232, height: 92)
            HStack(spacing: 5) {
                Circle()
                    .fill(Ink.muted)
                    .frame(width: 15, height: 15)
                    .overlay(Text(number).font(.system(size: 9.5, weight: .bold)).foregroundStyle(Ink.paper))
                Text(caption).font(.system(size: 12, weight: .medium)).foregroundStyle(Ink.muted)
            }
        }
    }

    private var actions: some View {
        VStack(spacing: 8) {
            if setup.browserConnected {
                HStack(spacing: 12) {
                    Button("Continue") { setup.finishBrowserStep(skipped: false) }
                        .buttonStyle(InkButtonStyle())
                        .keyboardShortcut(.defaultAction)
                    Button("Add another profile…") { setup.openBrowserInstall() }
                        .buttonStyle(QuietButtonStyle())
                }
            } else {
                HStack(spacing: 12) {
                    Button("Open Chrome & Extension Folder") { setup.openBrowserInstall() }
                        .buttonStyle(InkButtonStyle())
                    Button(copied ? "Path copied" : "Copy path") {
                        setup.copyExtensionPath()
                        copied = true
                    }
                    .buttonStyle(QuietButtonStyle())
                }
                Button("Skip for now") { setup.finishBrowserStep(skipped: true) }
                    .buttonStyle(QuietButtonStyle())
            }
        }
    }
}
