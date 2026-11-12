//
//  RTryAgainPill.swift
//  G5: the one "try again" a failed page offers: a raised pill with a little blue in the words (accent text),
//  the same everywhere (goals, what I know), so a retry always looks like one. Words are fixed.
//
import SwiftUI

struct RTryAgainPill: View {
    static let title = "try again"

    let action: () -> Void

    var body: some View {
        RPill(title: Self.title, style: .tryAgain, size: .medium, look: .paper, action: action)
            .accessibilityIdentifier("tryAgain.pill")
    }
}

#Preview {
    RTryAgainPill {}
        .padding()
        .background(RColor.backgroundCanvas)
}
