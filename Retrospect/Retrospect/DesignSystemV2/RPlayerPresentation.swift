//
//  RPlayerPresentation.swift
//  F313 (founder, 16 Nov: "how the card transforms into the background, how the page comes up"): how the
//  full-screen player opens, stands and is dragged away, for the episode player and the brief alike. From his
//  recording (pipeline/state/references/podcast-open-16nov/ANALYSIS.md):
//    open     the player appears in place at full size, never sliding up: a card with the display's corners,
//             its content washed out (opacity.playerContentFrom). After motion.duration.playerOpenHold the
//             content fades in and the bottom corners settle square over motion.duration.playerOpenFade, and
//             the artwork's colours bloom behind the header (`rPlayerBloom`).
//    behind   the page it came from sits back: motion.scale.behindSheet, the display's corners, its top just
//             under the status bar, dimmed by background.behindPlayer. The one exception to "nothing moves
//             back on the Z axis" (DESIGN-TASTE F313), for the player only.
//    drag     a downward drag that starts off the words (or with the words at their top) moves the player 1:1
//             and rounds its corners at once; the page behind grows back and un-dims with the same number.
//             Past its top the player follows motion.gesture.playerRubberBand of the pull.
//    release  past motion.gesture.playerDismissShare of its height, or faster than
//             motion.gesture.playerDismissVelocity, it leaves on motion.spring.playerDismiss and the page
//             comes back to full; otherwise it returns on motion.spring.playerReturn.
//    Reduce Motion: a cross-fade; nothing scales or slides, the page behind only dims.
//  The maths is here, pure, so it is tested without touches (RPlayerPresentationTests). `RSheetHost` draws it
//  for a sheet asked for at the `.player` detent, so a page presents the player the way it presents any sheet.
//
import SwiftUI

/// Everything on screen as a function of one number, `p`: 0 with the player away (the page at full size),
/// 1 with the player open at rest.
enum RPlayerPresentation {

    // MARK: The page behind

    /// 1 with the player away, motion.scale.behindSheet with it open.
    static func backgroundScale(_ p: Double) -> Double {
        1 - (1 - RNumber.motionScaleBehindSheet) * clamp(p)
    }

    /// The share of background.behindPlayer laid over the page.
    static func backgroundDim(_ p: Double) -> Double {
        clamp(p)
    }

    /// The page's corners: square at full size, the display's own with the player open.
    static func backgroundRadius(_ p: Double, display: CGFloat) -> CGFloat {
        display * CGFloat(clamp(p))
    }

    /// How far below the screen's top the page's top edge sits: just under the status bar with the player open
    /// (space3 above the player's own top), on the screen's edge with it away.
    static func backgroundTop(_ p: Double, safeTop: CGFloat) -> CGFloat {
        max(safeTop - RDimension.space3, RDimension.space0) * CGFloat(clamp(p))
    }

    /// What to move the page by after scaling it about the top of the safe area, so its top edge lands on
    /// `backgroundTop` (the scale alone lifts the status bar's strip by its own share).
    static func backgroundShift(_ p: Double, safeTop: CGFloat) -> CGFloat {
        backgroundTop(p, safeTop: safeTop) - safeTop * CGFloat(1 - backgroundScale(p))
    }

    // MARK: The player

    /// The content's opacity while it arrives: `reveal` 0 the moment it appears, 1 at rest.
    static func contentOpacity(reveal: Double) -> Double {
        RNumber.opacityPlayerContentFrom + (1 - RNumber.opacityPlayerContentFrom) * clamp(reveal)
    }

    /// The player's bottom corners: the display's while it arrives or is off its rest, square at rest.
    static func bottomCorner(display: CGFloat, reveal: Double, lifted: Bool) -> CGFloat {
        lifted ? display : display * CGFloat(1 - clamp(reveal))
    }

    // MARK: The drag

    /// Whether a touch may become the drag: one that heads down more than across (a scrub or a sideways move is
    /// never the player's), and that starts off the words or with the words at their top (they scroll first).
    static func starts(translation: CGSize, at point: CGPoint, words: CGRect?, wordsAtTop: Bool) -> Bool {
        guard translation.height > 0, translation.height > abs(translation.width) else { return false }
        guard let words else { return wordsAtTop }
        return wordsAtTop || !words.contains(point)
    }

    /// `p` from a finger's drag, measured down from the player's rest.
    static func progress(dragDown distance: CGFloat, height: CGFloat) -> Double {
        guard height > 0 else { return 1 }
        return clamp(1 - Double(distance / height))
    }

    /// How far the player follows a pull up past its top.
    static func pullUp(_ distance: CGFloat) -> CGFloat {
        max(distance, RDimension.space0) * CGFloat(RNumber.motionGesturePlayerRubberBand)
    }

    /// Whether a release sends the player away: dragged past motion.gesture.playerDismissShare of its height, or
    /// flicked down faster than motion.gesture.playerDismissVelocity (points a second, positive down).
    static func dismisses(progress p: Double, velocity: CGFloat) -> Bool {
        1 - p > RNumber.motionGesturePlayerDismissShare || Double(velocity) > RNumber.motionGesturePlayerDismissVelocity
    }

    /// The coordinate space the drag and the words' frame are both read in.
    static let space = "rPlayerPresentation"

    private static func clamp(_ p: Double) -> Double {
        min(max(p, 0), 1)
    }
}

// MARK: - The page behind

/// The page behind the player: dimmed, rounded, scaled about the top and set down under the status bar, on the
/// canvas. With `progress` 0 it is the page as it was.
struct RPlayerBehind: ViewModifier {
    let progress: Double
    let safeTop: CGFloat
    let display: CGFloat
    let reduceMotion: Bool

    func body(content: Content) -> some View {
        content
            .overlay {
                RColor.backgroundBehindPlayer
                    .opacity(RPlayerPresentation.backgroundDim(progress))
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            // the clip runs to the screen's edges, so the status bar's strip is part of the rounded page
            .mask {
                RShape.rect(reduceMotion ? RDimension.space0 : RPlayerPresentation.backgroundRadius(progress, display: display))
                    .ignoresSafeArea()
            }
            .scaleEffect(reduceMotion ? 1 : RPlayerPresentation.backgroundScale(progress), anchor: .top)
            .offset(y: reduceMotion ? RDimension.space0 : RPlayerPresentation.backgroundShift(progress, safeTop: safeTop))
            .background {
                // what shows around the page once it sits back
                if progress > 0 {
                    RColor.backgroundCanvas.ignoresSafeArea()
                }
            }
    }
}

// MARK: - What the player's content tells the presentation

private struct RPlayerWordsKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// Marks the player's scrolling words: a drag that starts on them scrolls them, and only moves the player once
    /// they are at their top. Everywhere else on the player a downward drag is the player's.
    func rPlayerWords() -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: RPlayerWordsKey.self, value: proxy.frame(in: .named(RPlayerPresentation.space)))
            }
        }
    }

    /// The presentation's side: where the words are, in its own space.
    func onRPlayerWords(_ action: @escaping (CGRect?) -> Void) -> some View {
        onPreferenceChange(RPlayerWordsKey.self) { frame in
            Task { @MainActor in action(frame) }
        }
    }

    /// The artwork's colours blooming behind the player's header (F313): the artwork blown up, blurred and faint,
    /// centred near the header's leading end. It is part of the content, so it arrives with the content's fade.
    func rPlayerBloom(_ recipe: RArtworkRecipe) -> some View {
        background(alignment: .topLeading) {
            RPlayerBloom(recipe: recipe)
        }
    }
}

/// The bloom itself. It takes no room: it hangs from the content's top leading corner.
struct RPlayerBloom: View {
    let recipe: RArtworkRecipe
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if !reduceTransparency {
            RArtwork(recipe: recipe, size: RDimension.sizePlayerBloom)
                .blur(radius: RDimension.blurPlayerBloomMax)
                .opacity(RNumber.opacityPlayerBloom)
                // centred a little in from the content's corner, where the header's mark sits
                .offset(x: RDimension.space6 - RDimension.sizePlayerBloom / 2, y: RDimension.space6 - RDimension.sizePlayerBloom / 2)
                .frame(width: RDimension.space0, height: RDimension.space0, alignment: .topLeading)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }
}
