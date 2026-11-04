//
//  JournalRootModel.swift
//  JR.mount.drawer: what the live journal root keeps for one person: the drawer (JR-3) over their real
//  entries, whether it is open, and whether the account page (the one place to Log Out) is up. Built once
//  per person over their `LiveJournalData` (the root keys its subtree on that object, so a new person, or the
//  moment between sign-in and the store opening, is a new model and never the last person's list).
//
import Foundation
import Observation

@MainActor
@Observable
final class JournalRootModel {
    /// The person's journal: the same object the thread reads.
    @ObservationIgnored let journal: LiveJournalData
    /// The drawer's and the entry page's face over that journal.
    @ObservationIgnored let entries: LiveEntriesData
    @ObservationIgnored let drawer: DrawerModel

    var isDrawerOpen = false
    var accountShown = false

    init(journal: LiveJournalData) {
        self.journal = journal
        let entries = LiveEntriesData(journal)
        self.entries = entries
        // rows say "not available yet" until an entry page is mounted (JR.live.entry); a row that didn't send retries
        drawer = DrawerModel(data: entries, hereID: nil)
    }

    /// The journal's drawer button.
    func openDrawer() {
        isDrawerOpen = true
    }

    /// The drawer's foot: the account page. A second call while it is up does nothing; the drawer stays as it is.
    func openAccount() {
        guard !accountShown else { return }
        accountShown = true
    }
}
