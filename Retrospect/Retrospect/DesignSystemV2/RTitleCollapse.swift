//
//  RTitleCollapse.swift
//  F548 (founder, 3 Dec: "Have the journal header thing also apply to the podcasts page, as well as the goals
//  page, as well as the you page."): the tab pages have no keyboard, so their title (RPageTitle, the journal's
//  F541 V1 move) shrinks to the bar's centre as the content scrolls up under the bar. The trigger is a drag, so the
//  title tracks it point for point (INTERACTION-DESIGN §2): it holds for the first 8 pt, then goes from large to
//  small over the next 32, and back the same way, with no clock of its own. A release never rests part-way: the
//  scroll's own deceleration lands on the top or on the title fully small, as a system large title does. The
//  journal's title is the same view on a tap's spring instead (JournalHeaderFollow).
//  Reduce Motion: no travel; the title cross-fades between its two ends once the scroll reaches one.
//
import SwiftUI

enum RTitleCollapse {
    /// The first points of scroll leave the title alone.
    static let start = RDimension.space2
    /// Then it goes from large to small over this much more.
    static let travel = RDimension.space8
    /// Scrolled this far (40), the content has passed under the title by about its own height and it is small.
    static let end = start + travel

    /// How far the page can really scroll: its content and insets past its room. Nothing for a page that fits.
    static func reach(content: CGFloat, container: CGFloat, insets: CGFloat) -> CGFloat {
        max(0, content + insets - container)
    }

    /// How far the content has gone up under the bar. A pull past the top reads 0, and nothing reads past what
    /// the page can scroll: a rubber-band pull on a page that fits isn't content under the title.
    static func scrolled(offset: CGFloat, topInset: CGFloat, reach: CGFloat) -> CGFloat {
        min(max(0, offset + topInset), max(0, reach))
    }

    /// The title's progress for that distance: 0 large, 1 small, straight in between.
    static func progress(scrolled: CGFloat) -> CGFloat {
        min(1, max(0, (scrolled - start) / travel))
    }

    /// Where a release that would stop at `scrolled` comes to rest: never with the title part-way, so the top or
    /// the title fully small, whichever is nearer. A page that can't scroll that far is left alone.
    static func rest(_ scrolled: CGFloat, reach: CGFloat) -> CGFloat {
        guard reach >= end, scrolled > start, scrolled < end else { return scrolled }
        return scrolled < start + travel / 2 ? 0 : end
    }

    /// Reduce Motion: the title is one end or the other. It changes when the scroll reaches an end and keeps what
    /// it was in between, so it never flickers.
    static func reduced(_ current: CGFloat, progress: CGFloat) -> CGFloat {
        if progress >= 1 {
            return 1
        }
        if progress <= 0 {
            return 0
        }
        return current
    }
}

/// A tab page's title progress (0 large, 1 small), in an object of its own: only the title reads it, so the page's
/// body doesn't run again on every frame of a scroll.
@MainActor
@Observable
final class RTitleProgress {
    var value: CGFloat

    init(_ value: CGFloat = 0) {
        self.value = value
    }
}

/// A release lands on the top or on the title fully small, on the scroll's own deceleration.
private struct RTitleSettle: ScrollTargetBehavior {
    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        let reach = RTitleCollapse.reach(content: context.contentSize.height, container: context.containerSize.height, insets: 0)
        target.rect.origin.y = RTitleCollapse.rest(target.rect.origin.y, reach: reach)
    }
}

/// Reads how far the scroll view's content is under the bar and writes the title's progress, with no animation of
/// its own: the finger moves it. The reading only changes inside the title's 32 pt of travel, so the rest of a
/// scroll writes nothing.
private struct RTitleCollapseOnScroll: ViewModifier {
    let progress: RTitleProgress
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let insets = geometry.contentInsets
                let reach = RTitleCollapse.reach(
                    content: geometry.contentSize.height, container: geometry.containerSize.height,
                    insets: insets.top + insets.bottom
                )
                return RTitleCollapse.progress(
                    scrolled: RTitleCollapse.scrolled(offset: geometry.contentOffset.y, topInset: insets.top, reach: reach)
                )
            } action: { _, now in
                follow(now)
            }
            .scrollTargetBehavior(RTitleSettle())
    }

    private func follow(_ now: CGFloat) {
        guard reduceMotion else {
            progress.value = now
            return
        }
        let next = RTitleCollapse.reduced(progress.value, progress: now)
        guard next != progress.value else { return }
        withAnimation(RMotion.standard(RNumber.motionDurationFast)) { progress.value = next }
    }
}

extension View {
    /// F548: on a tab page's scroll view, moves `progress` (the bar's `.title(collapse:)`) with the content as it
    /// passes under the title, and back at the top.
    func rCollapsesTitle(_ progress: RTitleProgress) -> some View {
        modifier(RTitleCollapseOnScroll(progress: progress))
    }
}
