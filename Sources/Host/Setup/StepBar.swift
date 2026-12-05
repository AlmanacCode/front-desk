// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import SwiftUI

/// Where setup is, in one quiet line: Permissions · Browser · Ready. It sits in the window's title
/// bar row, level with the traffic lights.
struct StepBar: View {
    enum Step: Int, CaseIterable {
        case permissions, browser, ready

        var title: String {
            switch self {
            case .permissions: "Permissions"
            case .browser: "Browser"
            case .ready: "Ready"
            }
        }
    }

    let current: Step
    static let height: CGFloat = 28

    var body: some View {
        HStack(spacing: 10) {
            ForEach(Step.allCases, id: \.self) { step in
                if step != .permissions {
                    Rectangle().fill(Ink.line).frame(width: 18, height: 1)
                }
                HStack(spacing: 5) {
                    marker(step)
                    Text(step.title)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(step == current ? Ink.ink : Ink.muted)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: Self.height)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Step \(current.rawValue + 1) of \(Step.allCases.count): \(current.title)")
    }

    @ViewBuilder private func marker(_ step: Step) -> some View {
        if step.rawValue < current.rawValue {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(Ink.success)
        } else if step == current {
            Circle().fill(Ink.ink).frame(width: 6, height: 6).frame(width: 11, height: 11)
        } else {
            Circle().strokeBorder(Ink.muted.opacity(0.6), lineWidth: 1).frame(width: 6, height: 6)
                .frame(width: 11, height: 11)
        }
    }
}

/// A setup page: the step bar in the title bar row, and the page under it.
struct StepPage<Content: View>: View {
    let step: StepBar.Step
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            StepBar(current: step)
            content.frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        // The window's content runs under its transparent title bar; the step bar takes that row.
        .ignoresSafeArea(.container, edges: .top)
    }
}
