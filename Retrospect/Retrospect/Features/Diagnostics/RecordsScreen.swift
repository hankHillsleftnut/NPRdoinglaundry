//
//  RecordsScreen.swift
//  Which page is showing, recorded with the closed list's ids (`Platform.Diagnostics.Screen`): the root's pages
//  (sign in, the invite gate, the first run, the journal, the update page) and settings. The same events go in
//  "send a report" and, while "help improve retro" is on, to `POST /v2/events` (contract 00 §5b), which is how we
//  see where people start and where they stop. An id only: never a title, never what a page holds.
//
import SwiftUI

extension Platform.AppEnvironment {
    /// One page left, one shown, recorded in that order. The same page on both sides records nothing.
    func pageChanged(from old: Platform.Diagnostics.Screen? = nil, to new: Platform.Diagnostics.Screen? = nil) {
        guard old != new else { return }
        Task { [diagnostics] in
            if let old {
                await diagnostics.record(.event(.screenLeft(old)))
            }
            if let new {
                await diagnostics.record(.event(.screenShown(new)))
            }
        }
    }
}

extension NewAppRoot.Screen {
    /// The page as the closed list names it; nil for the pages with nothing to count (blank, locked, paused, the
    /// store's retry page). "you're in" and the waitlist are inside the gate and are not told apart here.
    var reported: Platform.Diagnostics.Screen? {
        switch self {
        case .signIn: .signIn
        case .inviteGate: .inviteGate
        case .firstRun: .firstRun
        case .journal: .journal
        case .updateRequired: .updateRequired
        // a default on purpose: a page added to the root later (the consent branches add one) compiles, uncounted
        default: nil
        }
    }
}

private struct RecordsScreen: ViewModifier {
    let screen: Platform.Diagnostics.Screen
    /// Optional: previews and sample pages have no platform and record nothing.
    @Environment(Platform.AppEnvironment.self) private var platform: Platform.AppEnvironment?

    func body(content: Content) -> some View {
        content
            .onAppear { platform?.pageChanged(to: screen) }
            .onDisappear { platform?.pageChanged(from: screen) }
    }
}

extension View {
    /// Records this page as shown when it appears and as left when it goes.
    func recordsScreen(_ screen: Platform.Diagnostics.Screen) -> some View {
        modifier(RecordsScreen(screen: screen))
    }
}
