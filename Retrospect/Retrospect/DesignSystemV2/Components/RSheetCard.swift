//
//  RSheetCard.swift
//  F346 (founder, 16 Nov: "I want it to slide up ... the general card feel of the original ... it should have a
//  border and it should feel like it's a part of our design system. The entire page that comes up should have
//  a tab so that [people] know they can pull it down ... the card itself needs to be a beautiful card"): the
//  player and the brief as a card page (`RSheetDetent.card`). It rises from below on motion.spring.sheet, as
//  every sheet does, from the top safe area to the screen's foot. The card: background.raised, radius.sheet on
//  its top corners (F351: rounder, toward the screen's own corner), one continuous edge (F352: depth.stroke.rim
//  along the top and round both top corners in one stroke, fading out down the sides, nothing along the foot),
//  and the sheet's grabber (36 × 5 border.strong) at its top, the tab that says it pulls down. Behind it
//  everything is the canvas (F318), never a dimmed page.
//  F353: nothing on the card is redrawn while it moves. No shadow and no blur; the edge is one static stroke
//  under a static fade; the host moves the card by its offset alone, leaves the page behind still (the canvas
//  only fades over it), and starts the rise once the card's content has been laid out.
//  A downward drag that starts anywhere off the scrolling words (the grabber, the header, the transport), or
//  on the words while they are at their top, pulls the card down with the finger; the release is the sheet's
//  own (motion.gesture.dismissDistance, dismissVelocity). A touch that became the drag never fires a tap (F311).
//
import os
import SwiftUI

/// The card page itself, without the presentation: the host moves it.
struct RSheetCard<Content: View>: View {
    @ViewBuilder let content: () -> Content
    @Environment(\.colorSchemeContrast) private var contrast

    /// F351: the sheet's own radius on the card's top corners.
    static var radius: CGFloat {
        RDimension.radiusSheet
    }

    /// F352: how far down the sides the edge runs before it has faded out.
    static var edgeFade: CGFloat {
        radius + RDimension.space16
    }

    private var shape: UnevenRoundedRectangle {
        RShape.top(Self.radius)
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
        // F352: one stroke, one colour, along the top and round both top corners with no join, fading out down
        // the sides; the fade's frame ends before the foot, so nothing is drawn along the bottom edge.
        // Increase Contrast: a control line
        .overlay(alignment: .top) {
            shape.strokeBorder(contrast == .increased ? RColor.borderControl : RColor.depthStrokeRim, lineWidth: RDimension.sizeBorderDefault)
                .mask(alignment: .top) {
                    LinearGradient(
                        stops: [
                            .init(color: RColor.textPrimary, location: 0),
                            .init(color: RColor.textPrimary, location: Self.radius / Self.edgeFade),
                            .init(color: RColor.textPrimary.opacity(0), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom
                    )
                    .frame(height: Self.edgeFade)
                }
                .allowsHitTesting(false)
        }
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

    /// F353: the rise as a signpost interval ("card rise"), so Instruments' hitch track can be read against it.
    static let signposter = OSSignposter(subsystem: "com.shauryanarang.Retrospect", category: "sheet")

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
