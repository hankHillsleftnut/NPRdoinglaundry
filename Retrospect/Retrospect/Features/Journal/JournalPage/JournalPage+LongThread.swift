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
/// really is, with its foot at the foot of the room inside the insets. Keyed on loading alone, so a usual day that
/// turns lazy through a send is not re-opened: a send keeps its own motion.
struct LongThreadOpening: ViewModifier {
    /// The thread has finished loading.
    let loaded: Bool
    /// `JournalPage.lazyThreadEnd` of the thread as it is now; nil for a usual day.
    let end: String?

    func body(content: Content) -> some View {
        ScrollViewReader { proxy in
            content.task(id: loaded) {
                guard loaded, let end else { return }
                proxy.scrollTo(end, anchor: .bottom)
            }
        }
    }
}
