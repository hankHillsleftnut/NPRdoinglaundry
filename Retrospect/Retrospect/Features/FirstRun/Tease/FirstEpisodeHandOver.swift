//
//  FirstEpisodeHandOver.swift
//  Change 49 (F154, F223), redone for F276 (change 5, pick 49-D): the first episode's player and the paywall's mini
//  player are one object. When the tease ends the sheet collapses up into the mini player at the top of the paywall
//  and pulls the paywall up behind it, as one continuous move on a slower sheet spring with no overshoot:
//  - the sheet's frame shrinks from the full sheet to the mini player's frame (its corners easing to the pill's);
//  - the sheet's own words fade in the first third, so they never squeeze;
//  - the paywall rises with the sheet's foot, its mini player riding at the bottom of the shrinking sheet;
//  - in the last third the sheet's surface fades into the mini player under it, by then in the same place: no cut,
//    no flash; a soft haptic as it lands.
//  The matched-geometry version (14 Nov) cut on the phone: the paywall's page arrived a frame after the sheet went, so
//  there was nothing to match. Here the sheet is held over the page until the mini player has been measured.
//  Nothing moves back on the Z axis: the sheet only shrinks into its own place, the paywall only rises.
//  After the paywall, first home's bottom mini player is the one now-playing surface (F274, `NowPlayingSurface`).
//  Reduce Motion: a short cross-fade, as before.
//
import SwiftUI

enum FirstEpisodeHandOver {
    /// The collapse: the sheet's spring, slower, critically damped (no overshoot, so nothing ever passes its place).
    static let collapseResponse = RNumber.motionSpringSheetResponse * 1.4 // literal-ok: F223 slower than the sheet
    static let collapseDamping = 1.0 // literal-ok: no overshoot on the way up
    static var collapse: Animation {
        RMotion.released(response: collapseResponse, damping: collapseDamping, velocity: 0)
    }

    /// The share of the move by which the sheet's own words have gone.
    static let wordsGone: CGFloat = 0.35 // literal-ok: the first third
    /// The share of the move after which the sheet's surface fades into the mini player under it.
    static let surfaceFadeFrom: CGFloat = 0.7 // literal-ok: the last third
    /// Until the mini player is measured, the paywall waits this far down, out of sight under the sheet.
    static let unmeasuredRise: CGFloat = 2000 // literal-ok: below any screen

    /// The sheet's words: full at the start, gone by `wordsGone`.
    static func wordsOpacity(_ progress: CGFloat) -> Double {
        Double(min(max(1 - progress / wordsGone, 0), 1))
    }

    /// The sheet's surface: whole until `surfaceFadeFrom`, then fading into the mini player, gone as it lands.
    static func surfaceOpacity(_ progress: CGFloat) -> Double {
        Double(min(max(1 - (progress - surfaceFadeFrom) / (1 - surfaceFadeFrom), 0), 1))
    }

    /// The sheet's frame on the way: the full sheet at 0, the mini player's frame at 1.
    static func frame(from sheet: CGRect, to mini: CGRect, progress: CGFloat) -> CGRect {
        let p = min(max(progress, 0), 1)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
            a + (b - a) * p
        }
        return CGRect(
            x: mix(sheet.minX, mini.minX),
            y: mix(sheet.minY, mini.minY),
            width: mix(sheet.width, mini.width),
            height: mix(sheet.height, mini.height)
        )
    }

    /// How far below its place the paywall starts: its mini player at the foot of the full sheet.
    static func rise(sheet: CGRect, mini: CGRect) -> CGFloat {
        max(sheet.maxY - mini.maxY, 0)
    }

    /// The corners on the way: the sheet's top corners (square at its foot) easing to the mini player's pill.
    static func corners(progress: CGFloat, miniHeight: CGFloat) -> (top: CGFloat, bottom: CGFloat) {
        let p = min(max(progress, 0), 1)
        let pill = miniHeight / 2
        return (RDimension.radiusSheet + (pill - RDimension.radiusSheet) * p, pill * p)
    }

    /// The full sheet in a page's space (origin at the safe area's top left): from where its surface rises under the
    /// status bar (as `PlayerSheetScreen` draws it) to the foot of the screen.
    static func sheetFrame(size: CGSize, insets: EdgeInsets) -> CGRect {
        let surfaceRise = max(insets.top - RDimension.space12, RDimension.space0)
        return CGRect(x: 0, y: -surfaceRise, width: size.width, height: size.height + surfaceRise + insets.bottom)
    }

    /// Where the paywall's mini player is, for the host's collapse.
    struct TargetKey: PreferenceKey {
        static var defaultValue: Anchor<CGRect>? {
            nil
        }

        static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
            value = value ?? nextValue()
        }
    }
}

private struct FirstEpisodeCollapsingKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// F330: the page is being pulled up behind the collapsing first-episode sheet right now, so what it builds can
    /// arrive with the sheet's landing instead of before it (under the sheet, unseen).
    var firstEpisodeCollapsing: Bool {
        get { self[FirstEpisodeCollapsingKey.self] }
        set { self[FirstEpisodeCollapsingKey.self] = newValue }
    }
}

extension View {
    /// The paywall's end of the hand-over: marks the mini player the sheet collapses into.
    func firstEpisodeHandOverTarget() -> some View {
        anchorPreference(key: FirstEpisodeHandOver.TargetKey.self, value: .bounds) { $0 }
    }

    /// The host's end: while `active`, holds `sheet` over the page and collapses it into the mini player the page marks
    /// (`firstEpisodeHandOverTarget`), pulling the page up behind it; `landed` fires once it has become the mini player.
    func firstEpisodeCollapse(
        active: Bool,
        @ViewBuilder sheet: @escaping () -> some View,
        landed: @escaping () -> Void
    ) -> some View {
        modifier(FirstEpisodeCollapse(active: active, sheet: sheet, landed: landed))
    }
}

private struct FirstEpisodeCollapse<Sheet: View>: ViewModifier {
    let active: Bool
    let sheet: () -> Sheet
    let landed: () -> Void
    @State private var progress: CGFloat = 0
    /// The mini player's resting frame and the full sheet's, in the page's space, once the paywall has laid out.
    @State private var mini: CGRect?
    @State private var full: CGRect?
    @State private var lands = 0

    func body(content: Content) -> some View {
        content
            .environment(\.firstEpisodeCollapsing, active)
            // measured before the rise below, so it is the mini player's resting place
            .overlayPreferenceValue(FirstEpisodeHandOver.TargetKey.self) { target in
                GeometryReader { proxy in
                    Color.clear
                        .onChange(of: active ? target.map { proxy[$0] } : nil, initial: true) { _, rect in
                            guard active, let rect, mini == nil else { return }
                            mini = rect
                            full = FirstEpisodeHandOver.sheetFrame(size: proxy.size, insets: proxy.safeAreaInsets)
                            // the rise is set first, on its own; the collapse starts on the next turn, so only the
                            // collapse is animated
                            Task { @MainActor in start() }
                        }
                }
                .allowsHitTesting(false)
            }
            .offset(y: active ? (1 - progress) * rise : 0)
            .overlay {
                if active {
                    GeometryReader { proxy in
                        let sheetFrame = FirstEpisodeHandOver.sheetFrame(size: proxy.size, insets: proxy.safeAreaInsets)
                        CollapsingSheet(
                            progress: progress,
                            sheetFrame: sheetFrame,
                            mini: mini ?? sheetFrame,
                            screenTop: -proxy.safeAreaInsets.top,
                            sheet: sheet
                        )
                    }
                }
            }
            .sensoryFeedback(RHaptic.sheetSnap, trigger: lands)
            .onChange(of: active) { _, now in
                if !now {
                    progress = 0
                    mini = nil
                    full = nil
                }
            }
    }

    /// The paywall starts with its mini player at the foot of the full sheet; until it is measured, out of sight.
    private var rise: CGFloat {
        guard let mini, let full else { return FirstEpisodeHandOver.unmeasuredRise }
        return FirstEpisodeHandOver.rise(sheet: full, mini: mini)
    }

    private func start() {
        guard active, mini != nil, progress == 0 else { return }
        withAnimation(FirstEpisodeHandOver.collapse) {
            progress = 1
        } completion: {
            lands += 1
            landed()
        }
    }
}

/// The sheet on its way into the mini player, one frame at a time.
private struct CollapsingSheet<Sheet: View>: View, Animatable {
    var progress: CGFloat
    let sheetFrame: CGRect
    let mini: CGRect
    /// The screen's top, in the page's space (above the safe area).
    let screenTop: CGFloat
    let sheet: () -> Sheet

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    var body: some View {
        let frame = FirstEpisodeHandOver.frame(from: sheetFrame, to: mini, progress: progress)
        let corners = FirstEpisodeHandOver.corners(progress: progress, miniHeight: mini.height)
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: corners.top,
            bottomLeadingRadius: corners.bottom,
            bottomTrailingRadius: corners.bottom,
            topTrailingRadius: corners.top,
            style: RCorner.style
        )
        ZStack(alignment: .topLeading) {
            // the sheet's underlay above it, under the status bar, going as the sheet leaves the top
            RColor.backgroundUnderlay
                .frame(width: sheetFrame.width, height: max(frame.minY - screenTop, RDimension.space0))
                .offset(y: screenTop)
                .opacity(1 - Double(progress))
            ZStack(alignment: .topLeading) {
                shape
                    .fill(RColor.backgroundRaised)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: frame.minX, y: frame.minY)
                // the sheet's words, held at their place and size and cut by the shrinking surface
                sheet()
                    .opacity(FirstEpisodeHandOver.wordsOpacity(progress))
                    .mask(alignment: .topLeading) {
                        shape
                            .frame(width: frame.width, height: frame.height)
                            .offset(x: frame.minX, y: frame.minY)
                    }
            }
            .opacity(FirstEpisodeHandOver.surfaceOpacity(progress))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .allowsHitTesting(progress < 1)
        .accessibilityHidden(true)
    }
}
