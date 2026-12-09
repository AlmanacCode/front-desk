// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import SwiftUI

/// "Remove Front Desk…": what goes, said plainly, then the one line that it is gone.
struct RemoveSheet: View {
    let appName: String
    let actions: SettingsWindow.Actions
    @Environment(\.dismiss) private var dismiss
    @State var left: [String]? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let left {
                IconBadge(symbol: "checkmark", done: true, size: 36)
                Text("\(appName) is removed.")
                    .font(Ink.display(17)).tracking(-0.2).foregroundStyle(Ink.ink)
                    .padding(.top, 14)
                Text("If it still shows in System Settings, it disappears after a restart.")
                    .font(.system(size: 13)).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                if !left.isEmpty {
                    Text("These stayed, because they hold something else:\n" + left.joined(separator: "\n"))
                        .font(.system(size: 11, design: .monospaced)).foregroundStyle(Ink.muted)
                        .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 10)
                }
                HStack {
                    Spacer()
                    Button("Done") { actions.quit() }.buttonStyle(InkButtonStyle()).keyboardShortcut(.defaultAction)
                }
                .padding(.top, 20)
            } else {
                Text("Remove \(appName)?")
                    .font(Ink.display(17)).tracking(-0.2).foregroundStyle(Ink.ink)
                Text(
                    LocalizedStringKey(
                        "This removes \(appName) and everything it added to your Mac: the skills it gave your agents, "
                            + "the `computer` command, its settings and caches. Agents won’t be able to use your apps.")
                )
                .font(.system(size: 13)).foregroundStyle(Ink.muted).lineSpacing(1.5)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 8)
                HStack(spacing: 16) {
                    Spacer()
                    Button("Cancel") { dismiss() }.buttonStyle(QuietButtonStyle()).keyboardShortcut(.cancelAction)
                    Button("Remove") { left = actions.remove() }.buttonStyle(InkButtonStyle())
                }
                .padding(.top, 20)
            }
        }
        .padding(24)
        .frame(width: 440, alignment: .leading)
        .background(Ink.paper)
    }
}
