//
//  RSourceRowConnectPill.swift
//  CN.connect: the source row's "+ connect" pill (Paper 21B9-0), kept in one place on purpose.
//  Founder, 26 Oct: Paper's pill is a flat soft cream pill with a very subtle outer shadow, not the
//  raised pill's light inner lip. It draws SH.composer's Paper look (#202: c:pill/raised rest D9Z-0,
//  pressed DA6-0, from the depth.boxShadow.pill.raised tokens); the old raised look stays as it is
//  everywhere else. No shadow values of its own.
//
import SwiftUI

struct RSourceRowConnectPill: View {
    /// The source it connects: VoiceOver hears "connect health", not a bare "connect".
    let source: String
    /// A source that stopped working says "reconnect" instead (F34).
    var reconnect = false
    /// Settings rows (F34): words only, and as wide as "reconnect" whichever word shows, so the buttons line up
    /// down the page. Onboarding's keeps Paper's "+ connect".
    var fixedWidth = false
    let action: () -> Void

    /// The pill's one word; also what VoiceOver says before the source's name.
    var accessibilityWord: String {
        reconnect ? "reconnect" : "connect"
    }

    var body: some View {
        RPill(
            title: accessibilityWord, symbol: fixedWidth || reconnect ? nil : "plus", style: .raised,
            widthFits: fixedWidth ? "reconnect" : nil, look: .paper, action: action
        )
        .accessibilityLabel("\(accessibilityWord) \(source)")
    }
}
