//
//  JournalPage+LongThread.swift
//  A day long enough to lay out lazily (`JournalPage.lazyThreadFrom` rows) opens on its last row by identity. The edge
//  anchors alone can open it on an estimate of its end that no row reaches, so the page under the brief shows no
//  thread at all: the `many` sample since #429's ink rows made each row slower to lay out (snapshots on main, 3 Dec).
//  A usual day's height is exact and it keeps the edge anchors alone.
//
import SwiftUI

extension JournalPage {
    /// The last row of a thread long enough to lay out lazily; nil for a usual day. Topic lines ride on the row
    /// they open, so they are not rows of their own.
    static func lazyThreadEnd(_ items: [JournalViewModel.Item]) -> String? {
        guard items.count(where: { !$0.isTopicBreak }) >= lazyThreadFrom else { return nil }
        return items.last(where: { !$0.isTopicBreak })?.id
    }
}

/// Opens a lazy thread on its last row once it has loaded: scrolling to the row by identity lays it out where it
/// really is, then the thread rests on its end inside the insets. Only on opening: a send keeps its own motion.
struct LongThreadOpening: ViewModifier {
    /// `JournalPage.lazyThreadEnd` once the thread has loaded, else nil.
    let end: String?
    @Binding var position: ScrollPosition

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.task(id: end != nil) {
                guard let end else { return }
                proxy.scrollTo(end, anchor: .bottom)
                await Task.yield()
                guard !Task.isCancelled else { return }
                position.scrollTo(edge: .bottom)
            }
        }
    }
}
