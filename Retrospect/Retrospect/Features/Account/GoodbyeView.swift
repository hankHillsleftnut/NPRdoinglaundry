//
//  GoodbyeView.swift
//  ST.live.delete: the screen between "the account is gone" and the splash. Undrawn (the founder approves a still):
//  one empty line on the canvas, no controls; the model ends the session after 1.5 s.
//
import SwiftUI

extension EnvironmentValues {
    /// Set by the live account page while the goodbye is due; the settings root covers its stack with `GoodbyeView`.
    @Entry var accountGoodbye: Binding<Bool> = .constant(false)
    /// Set by the app's root. A page outside settings that can delete the account (the privacy page, once "not now" was
    /// pressed) hands its deletion model up as it is made: the erase takes that page off screen, so the root, which
    /// stays, is what covers itself with `GoodbyeView` until the session ends. Default: nothing.
    @Entry var accountLeaving: (AccountDeletionModel) -> Void = { _ in }
}

struct GoodbyeView: View {
    static let line = "your account is gone."
    static let subline = "thank you for the time you gave this."

    var body: some View {
        ZStack {
            RColor.backgroundCanvas.ignoresSafeArea()
            REmptyLine(line: Self.line, subline: Self.subline, symbol: "hand.wave")
        }
        .accessibilityElement(children: .combine)
        // an overlay on the settings stack: modal, so VoiceOver can't move to the account page underneath
        .accessibilityAddTraits(.isModal)
        .accessibilityIdentifier("screen.goodbye")
        // the screen has no controls and lasts 1.5 s: say it, so VoiceOver hears the account is gone
        .onAppear { AccessibilityNotification.Announcement("\(Self.line) \(Self.subline)").post() }
    }
}

#if DEBUG
#Preview("goodbye") { GoodbyeView() }
#endif
