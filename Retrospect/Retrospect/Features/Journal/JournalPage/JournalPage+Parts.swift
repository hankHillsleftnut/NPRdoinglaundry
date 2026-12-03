//
//  JournalPage+Parts.swift
//  Two small views of the journal page (moved out of JournalPage.swift, which had outgrown its length): the
//  note of the brief's place as it plays, and one of your messages in the thread.
//
import SwiftUI

/// Notes the brief's place as it plays (PERF-AUDIT-1 A9). Read on the page itself, the position rebuilt the whole
/// journal four times a second during playback; here it reruns nothing but this empty view.
struct JournalPositionNote: View {
    let model: JournalViewModel

    var body: some View {
        Color.clear
            .onChange(of: model.playback?.position) { model.notePosition() }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// One of your messages in the thread (change 5 · F82 F85): your words in a bubble on the trailing side, its
/// saving state under it when there is something to say, its retry, and its long-press menu (copy, and
/// "open this entry ›" once the entry page is wired).
struct JournalEntryRow: View {
    let entry: Flows.Journal.Entry
    let model: JournalViewModel
    @State private var menuOpen = false

    var body: some View {
        // F316: the menu is the bubble's own, so only the bubble lifts and the menu opens under it, on its side
        RMessageBubble(
            text: entry.text, delivery: JournalViewModel.delivery(entry),
            retry: { Task { await model.retry(entry) } },
            menu: .init(isPresented: $menuOpen, rows: model.menu(for: entry))
        )
        .accessibilityIdentifier("journal.entry.\(entry.id)")
    }
}
