//
//  JournalSendMotion.swift
//  B.chat-motion (change 5b · F121 F129): how what you send arrives in the thread. The founder liked two:
//  A "lift and place" (the default): your words lift out of the box and travel up to their line, settling
//  on the sheet spring as the thread makes room. B "develop in place": they appear on their line out of
//  focus and faint, and develop sharp, like a print. B stays behind a DEBUG-only switch (settings, under
//  "shake to send a report") so he can compare them on his phone; a release build is always A.
//  Reduce Motion: both are the 140 ms cross-fade.
//
import SwiftUI

enum JournalSendMotion: String, CaseIterable {
    case liftAndPlace = "A"
    case developInPlace = "B"

    /// The DEBUG switch's key (an `@AppStorage` bool: on means B).
    static let debugKey = "JournalSendMotionB"

    /// The motion in use: A, unless a DEBUG build has B switched on.
    static var current: Self {
        #if DEBUG
        UserDefaults.standard.bool(forKey: debugKey) ? .developInPlace : .liftAndPlace
        #else
        .liftAndPlace
        #endif
    }

    /// The arrival. `rise` is how far below its line the box's words are (the composer's height and margin):
    /// A starts the words there.
    func transition(rise: CGFloat, reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return AnyTransition.opacity.animation(RMotion.standard(RNumber.motionDurationFast))
        }
        let removal = AnyTransition.opacity.animation(RMotion.exit(RNumber.motionDurationBase))
        switch self {
        case .liftAndPlace:
            return .asymmetric(
                insertion: AnyTransition.offset(y: Self.start(rise: rise))
                    .combined(with: .opacity)
                    .animation(RMotion.sheet),
                removal: removal
            )
        case .developInPlace:
            return .asymmetric(
                insertion: AnyTransition.modifier(active: JournalDeveloping(on: true), identity: JournalDeveloping(on: false))
                    .animation(RMotion.standard(RNumber.motionDurationSlow)),
                removal: removal
            )
        }
    }

    /// A's start: the box's words, never above the line (a missing measure starts it one step low).
    static func start(rise: CGFloat) -> CGFloat {
        max(rise, RDimension.space3)
    }
}

/// B's undeveloped state: faint and out of focus, on its own line.
struct JournalDeveloping: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: on ? RDimension.space2 : 0)
            .opacity(on ? 0 : 1)
    }
}
