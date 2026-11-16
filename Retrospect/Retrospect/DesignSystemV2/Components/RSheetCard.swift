//
//  RSheetCard.swift
//  F346 (founder, 16 Nov: "I want it to slide up ... the general card feel of the original ... it should have a
//  border and it should feel like it's a part of our design system. The entire page that comes up should have
//  a tab so that [people] know they can pull it down ... the card itself needs to be a beautiful card"): the
//  player and the brief as a card page (`RSheetDetent.card`). It rises from below on motion.spring.sheet, as
//  every sheet does, from the top safe area to the screen's foot. The card: background.raised, radius.card on
//  its top corners, a card's own edge (depth.stroke.inner inside, depth.stroke.outer as the hairline round it,
//  depth.stroke.innerTop as the light along its top), and the sheet's grabber (36 × 5 border.strong) at its
//  top, the tab that says it pulls down. Behind it everything is the canvas (F318), never a dimmed page.
//  A downward drag that starts anywhere off the scrolling words (the grabber, the header, the transport), or
//  on the words while they are at their top, pulls the card down with the finger; the release is the sheet's
//  own (motion.gesture.dismissDistance, dismissVelocity). A touch that became the drag never fires a tap (F311).
//
import SwiftUI

/// The card page itself, without the presentation: the host moves it.
struct RSheetCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.colorSchemeContrast) private var contrast

    private var shape: UnevenRoundedRectangle {
        RShape.top(RDimension.radiusCard)
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            grabber
            content()
        }
        .padding(.horizontal, RDimension.layoutSheetInset)
        .frame(maxWidth: RDimension.layoutSheetMaxWidth, maxHeight: .infinity)
        .frame(maxWidth: .infinity)
        .background { RColor.backgroundRaised.ignoresSafeArea(edges: .bottom) }
        .clipShape(shape)
        // the card's edge, as the app's cards draw theirs (rRaised): the inner stroke, the light along the top,
        // and the hairline round it; Increase Contrast: a control line
        .overlay {
            shape.strokeBorder(
                contrast == .increased ? RColor.borderControl : RColor.depthStrokeInner, lineWidth: RDimension.sizeBorderDefault
            )
        }
        .overlay(alignment: .top) {
            shape.strokeBorder(RColor.depthStrokeInnerTop, lineWidth: RDimension.sizeBorderDefault)
                .mask(alignment: .top) { Rectangle().frame(height: RDimension.radiusCard) }
        }
        .overlay { shape.stroke(RColor.depthStrokeOuter, lineWidth: RDimension.sizeBorderHairline) }
        .accessibilityIdentifier("sheet.card")
    }

    /// The tab: the sheet's grabber, in a full-width row so the whole top of the card takes the pull.
    private var grabber: some View {
        RShape.pill
            .fill(RColor.borderStrong)
            .frame(width: RDimension.sizeGrabberWidth, height: RDimension.sizeGrabberHeight)
            .padding(.top, RDimension.layoutSheetTop)
            .padding(.bottom, RDimension.layoutSheetGrabberGap)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
            .accessibilityIdentifier("sheet.card.grabber")
    }
}

// MARK: - Where the card's pull may start

enum RSheetCardDrag {
    /// The coordinate space the drag and the words' frame are both read in.
    static let space = "rSheetCard"

    /// Whether a touch may become the pull: one that heads down more than across (a scrub or a sideways move is
    /// never the card's), and that starts off the scrolling words, or on them while they are at their top (they
    /// scroll first). With no words marked, the scroll's own top decides, as on every sheet.
    static func starts(translation: CGSize, at point: CGPoint, words: CGRect?, wordsAtTop: Bool) -> Bool {
        guard translation.height > 0, translation.height > abs(translation.width) else { return false }
        guard let words else { return wordsAtTop }
        return wordsAtTop || !words.contains(point)
    }
}

private struct RSheetWordsKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        value = value ?? nextValue()
    }
}

extension View {
    /// Marks a card page's scrolling words: a drag that starts on them scrolls them, and only pulls the card once
    /// they are at their top. Everywhere else on the card a downward drag pulls it down.
    func rSheetWords() -> some View {
        background {
            GeometryReader { proxy in
                Color.clear.preference(key: RSheetWordsKey.self, value: proxy.frame(in: .named(RSheetCardDrag.space)))
            }
        }
    }

    /// The host's side: where the words are, in the card's own space.
    func onRSheetWords(_ action: @escaping (CGRect?) -> Void) -> some View {
        onPreferenceChange(RSheetWordsKey.self) { frame in
            Task { @MainActor in action(frame) }
        }
    }
}
