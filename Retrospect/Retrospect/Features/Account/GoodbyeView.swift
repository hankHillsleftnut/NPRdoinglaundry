//
//  GoodbyeView.swift
//  ST.live.delete: the screen between "the account is gone" and the splash. Undrawn (the founder approves a still):
//  one empty line on the canvas, no controls; the model ends the session after 1.5 s.
//
import SwiftUI

extension EnvironmentValues {
    /// Set by the live account page while the goodbye is due; the settings root covers its stack with `GoodbyeView`.
    @Entry var accountGoodbye: Binding<Bool> = .constant(false)
}

struct GoodbyeView: View {
    var body: some View {
        ZStack {
            RColor.backgroundCanvas.ignoresSafeArea()
            REmptyLine(line: "your account is gone.", subline: "thank you for the time you gave this.", symbol: "hand.wave")
        }
        .accessibilityIdentifier("screen.goodbye")
    }
}

#if DEBUG
#Preview("goodbye") { GoodbyeView() }
#endif
