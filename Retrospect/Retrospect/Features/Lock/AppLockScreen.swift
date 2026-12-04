//
//  AppLockScreen.swift
//  LOCK, as picked (F570, B1 · glide): the page over a locked app is the You map, asleep. The same map as sign-in
//  (`RYouMapRest`'s geometry and orbs), colourless and with no names. Round 5 (F617, F627, F638): at its centre a
//  paper disc with the Face ID mark pressed into it, and under the web the name, "retrospect", pressed lightly into
//  the page. Face ID starts by itself, the map stirs and the mark lights; at yes the name leaves on its own clock and
//  the camera goes through the map. Nothing to press at rest. After a miss a soft shadow fills the disc and one lit
//  button rises, "try again", with a quieter "use passcode" under it.
//  Shown in its own window (`AppLockWindow`), so nothing the app has presented (a sheet, a cover) can sit above it.
//
//  VoiceOver: the map is one element ("retrospect is locked", "Opening with Face ID"); after a miss the two
//  buttons, with the line as the first one's hint. Reduce Motion: the map does not travel (`LockMapScript`) and the
//  buttons only fade.
//
import SwiftUI

struct AppLockScreen: View {
    enum Status: Equatable {
        /// Locked, and nothing has been asked yet (the app is not in front).
        case idle
        /// Face ID, or the passcode page, is up.
        case scanning
        /// Yes: the map is opening.
        case opening
        /// Not passed. `line` says so over the button; without it the person put the prompt away themselves.
        case missed(line: Bool)

        /// What an answer from the phone makes of the page. Nil: the page stays as it is and asks again when
        /// the app is in front.
        static func after(_ outcome: AppLock.Outcome) -> Status? {
            switch outcome {
            case .unlock: .opening
            case .askWhenActive: nil
            case .rest: .missed(line: false)
            case .failed: .missed(line: true)
            }
        }

        /// What the map does for it. A phone that asks with the passcode has the system's page over the map, so
        /// nothing creeps under it.
        func moment(_ method: AppLock.Method) -> LockMapView.Moment {
            switch self {
            case .idle: .asleep
            case .scanning: .looking(creeps: method != .passcode)
            case .opening: .opening
            case .missed: .missed
            }
        }
    }

    let method: AppLock.Method
    var status: Status = .idle
    /// The app has just started: the map lands. Otherwise it is already in place.
    var launch = false
    /// The page's own canvas. Dropped at yes, so the app shows under the map as it goes through (`LockHandoff`).
    var canvas = true
    /// F614, the quick path: at yes the map dissolves where it is, as the page under it dissolves in.
    var quick = false
    let retry: () -> Void
    let usePasscode: () -> Void
    /// Yes has reached the map: the page under the lock should start its words this many seconds from now.
    var opened: (Double) -> Void = { _ in }
    /// The last of the map has gone after yes.
    var gone: () -> Void = {}
    @Environment(\.rCompactHeight) private var compact

    var body: some View {
        ZStack {
            if canvas {
                RColor.backgroundCanvas.ignoresSafeArea()
            }
            LockMapView(moment: status.moment(method), launch: launch, quick: quick, opened: opened, gone: gone)
                .ignoresSafeArea()
                .accessibilityElement()
                .accessibilityLabel(AppLock.title)
                .accessibilityValue(AppLock.spokenStatus(method))
                .accessibilityAddTraits(.isHeader)
        }
        .safeAreaInset(edge: .bottom, spacing: RDimension.space0) {
            // round 5 §2.5: the group ends on the foot, 8 above the safe area (SPACING S3)
            LockMissControls(method: method, status: status, retry: retry, usePasscode: usePasscode)
                .padding(.horizontal, compact ? RDimension.space5 : RDimension.spaceScreenMargin)
                .padding(.bottom, RDimension.space2)
        }
        // once, at yes; a miss has none (the phone gives its own)
        .sensoryFeedback(RHaptic.reveal, trigger: status == .opening) { _, opening in opening }
        .accessibilityIdentifier("screen.LOCK")
    }
}

/// After a miss: one line, the lit "try again", and "use passcode" under it. They rise in once (100 ms after the
/// miss, so the map goes to sleep first) and, on "try again", fade where they are: they never travel back down
/// (STABILITY 11).
private struct LockMissControls: View {
    let method: AppLock.Method
    let status: AppLockScreen.Status
    let retry: () -> Void
    let usePasscode: () -> Void
    /// Opacity and blur (0 gone, 1 there), and the rise (0 below its place, 1 in it).
    @State private var shown = 0.0
    @State private var risen = 0.0
    @AccessibilityFocusState private var retryFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    // The film's rises: the line 6, the button 10, the passcode 8.
    private static let lineRise: CGFloat = 6 // literal-ok: F570 B1 miss rise
    private static let buttonRise: CGFloat = 10 // literal-ok: F570 B1 miss rise
    private static let passcodeRise: CGFloat = 8 // literal-ok: F570 B1 miss rise

    private var missed: Bool {
        if case .missed = status {
            true
        } else {
            false
        }
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            Text(AppLock.missedLine(method))
                .rText(.label)
                .foregroundStyle(RColor.textLabel)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                // only when the phone said no; the button still reads it, as its hint
                .opacity(status == .missed(line: true) ? 1 : 0)
                .accessibilityHidden(true)
                .modifier(effect(rise: Self.lineRise))
                // item 12: the line and its button (round 5 §2.5)
                .padding(.bottom, RDimension.space3)
            RButton(title: AppLock.retry, action: retry)
                .accessibilityHint(status == .missed(line: true) ? AppLock.missedLine(method) : "")
                .accessibilityFocused($retryFocused)
                .accessibilityIdentifier("applock.retry")
                .modifier(effect(rise: Self.buttonRise))
            RButton(title: AppLock.usePasscode, variant: .text, action: usePasscode)
                .accessibilityIdentifier("applock.passcode")
                .modifier(effect(rise: Self.passcodeRise))
                // pair 8: the action and its quieter alternative
                .padding(.top, RDimension.space2)
        }
        .allowsHitTesting(missed)
        .accessibilityHidden(!missed)
        .onChange(of: missed, initial: true) { was, missed in
            guard was != missed else {
                // as the page is first drawn (the launcher's still of a miss): in place, nothing plays
                shown = missed ? 1 : 0
                risen = missed ? 1 : 0
                return
            }
            if missed {
                withAnimation(RMotion.lockMissIn) {
                    shown = 1
                    risen = 1
                }
                retryFocused = true
            } else {
                withAnimation(RMotion.lockMissOut) {
                    shown = 0
                } completion: {
                    // faded out where they were; ready to rise again if there is another miss
                    if shown == 0 {
                        risen = 0
                    }
                }
            }
        }
    }

    private func effect(rise: CGFloat) -> LockMissEffect {
        LockMissEffect(shown: shown, risen: risen, rise: reduceMotion ? 0 : rise, blurs: !reduceMotion)
    }
}

/// The miss's arrival: opacity and a 5 pt blur clearing on one smoothstep, and a short rise.
private struct LockMissEffect: ViewModifier, Animatable {
    var shown: Double
    var risen: Double
    let rise: CGFloat
    let blurs: Bool

    private static let blur = 5.0 // literal-ok: F570 B1 miss blur

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(shown, risen) }
        set {
            shown = newValue.first
            risen = newValue.second
        }
    }

    func body(content: Content) -> some View {
        let seen = LockMapLayout.smoothstep(shown)
        content
            .opacity(seen)
            .blur(radius: blurs ? Self.blur * (1 - seen) : 0)
            .offset(y: rise * (1 - risen))
    }
}

/// The cover while the app is only out of sight (the app switcher, Control Center, the background inside the grace
/// period): the canvas and nothing else. It is not the lock page, so the app never says "locked" when it isn't,
/// and nothing lit flashes on the way back in.
struct AppLockShield: View {
    var body: some View {
        RColor.backgroundCanvas
            .ignoresSafeArea()
            .accessibilityHidden(true)
    }
}
