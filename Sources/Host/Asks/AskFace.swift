// SPDX-License-Identifier: MIT
// Copyright (c) 2026 Front Desk contributors

import AppKit
import Core
import SwiftUI

/// What an agent's tile says while it needs the person: the question with its two buttons, then
/// "your turn" while the window is in front for them, then a moment of "back to your app".
struct AskFace: Equatable {
    enum Look: Equatable {
        case asking
        /// The window is in front for the person. `veiled`: they may be typing a password, so the
        /// tile shows no picture and says the agent can't see.
        case personsTurn(veiled: Bool)
        /// Done; the person goes back to `app` in a moment unless they choose Stay.
        case handingBack(app: String)
    }

    let id: String
    let agent: String
    let nameTag: String
    let headline: String
    let why: String
    let says: String?
    let primary: String
    let secondary: String
    let appName: String
    var look: Look
    let openedAt: ContinuousClock.Instant

    init(_ ask: Ask, look: Look) {
        id = ask.id
        agent = ask.agent
        nameTag = ask.nameTag
        headline = ask.headline
        why = ask.why
        says = ask.says
        primary = ask.primary
        secondary = ask.secondary
        appName = ask.app.name
        self.look = look
        openedAt = ask.openedAt
    }

    /// The tile is this tall while it asks: room for two lines of question and the buttons.
    static let height: CGFloat = 236

    struct Actions {
        let primary: @MainActor (String) -> Void
        let notNow: @MainActor (String) -> Void
        let done: @MainActor (String) -> Void
        let stay: @MainActor (String) -> Void
    }
}

/// The ask face, drawn over the tile's card in Front Desk's paper and ink, with the wine dot of the
/// menu bar's "needs you".
struct AskFaceView: View {
    let face: AskFace
    let actions: AskFace.Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                tag
                Spacer(minLength: 0)
                if face.look == .asking {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        Text(age).font(.system(size: 11)).foregroundStyle(Ink.muted)
                    }
                }
            }
            Text(headline)
                .font(Ink.display(18))
                .foregroundStyle(Ink.ink)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)
            Text(why)
                .font(.system(size: 11.5))
                .foregroundStyle(Ink.muted)
                .fixedSize(horizontal: false, vertical: true)
            if face.look == .asking, let says = face.says {
                Text("\(face.nameTag) says: “\(says)”")
                    .font(.system(size: 11))
                    .foregroundStyle(Ink.muted)
                    .lineLimit(3)
            }
            Spacer(minLength: 0)
            HStack(spacing: 12) { buttons }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Ink.paper)
        .overlay(alignment: .leading) { Rectangle().fill(Ink.accent).frame(width: 3) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(face.nameTag) needs you")
    }

    private var tag: some View {
        HStack(spacing: 5) {
            AgentMark(name: face.agent, size: 14)
            Text(face.nameTag).font(.system(size: 11, weight: .semibold)).lineLimit(1)
            Circle().fill(Ink.accent).frame(width: 6, height: 6)
        }
        .foregroundStyle(Ink.tagText)
        .padding(.horizontal, 6)
        .frame(height: 20)
        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(Ink.tagPaper))
        .overlay(
            RoundedRectangle(cornerRadius: 4, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
    }

    private var headline: String {
        switch face.look {
        case .asking: face.headline
        case .personsTurn: "Your turn in \(face.appName)"
        case .handingBack: "Thanks. \(face.nameTag) carries on."
        }
    }

    private var why: String {
        switch face.look {
        case .asking: face.why
        case .personsTurn(let veiled):
            veiled
                ? "You're signing in. \(face.nameTag) can't see this window until you're done."
                : "\(face.nameTag) waits until you're done, then carries on."
        case .handingBack(let app): "Back to \(app) in a moment."
        }
    }

    @ViewBuilder private var buttons: some View {
        switch face.look {
        case .asking:
            Button(face.primary) { actions.primary(face.id) }.buttonStyle(InkButtonStyle())
            Button(face.secondary) { actions.notNow(face.id) }.buttonStyle(QuietButtonStyle())
        case .personsTurn:
            Button("Done") { actions.done(face.id) }.buttonStyle(InkButtonStyle())
        case .handingBack:
            Button("Stay") { actions.stay(face.id) }.buttonStyle(QuietButtonStyle())
        }
    }

    private var age: String {
        let minutes = Int((ContinuousClock.now - face.openedAt).components.seconds / 60)
        return minutes < 1 ? "now" : "asked \(minutes) min ago"
    }
}
