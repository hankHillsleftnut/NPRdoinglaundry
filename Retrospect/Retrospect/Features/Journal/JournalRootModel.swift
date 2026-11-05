//
//  JournalRootModel.swift
//  JR.mount.drawer: what the live journal root keeps for one person: the drawer (JR-3) over their real
//  entries, whether it is open, and the entry
//  pages pushed over the drawer (JR.live.entry).
//  Built once per person over their `LiveJournalData` (the root keys its subtree on that object, so a new
//  person, or the moment between sign-in and the store opening, is a new model and never the last person's list).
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
    /// Entries deleted from their page so far: the root's warning haptic plays on each (the page has already gone).
    private(set) var deletes = 0
    /// The drawer's reload after a delete, kept so a test can wait for it.
    @ObservationIgnored private(set) var reloading: Task<Void, Never>?
    /// The entry pages pushed over the drawer (JR-4), by entry id. The stack's own back swipe edits it too, so
    /// the drawer's "here" mark follows the path rather than `back()`.
    var path: [String] = [] {
        didSet { drawer.hereID = path.last }
    }

    init(journal: LiveJournalData) {
        self.journal = journal
        let entries = LiveEntriesData(journal)
        self.entries = entries
        drawer = DrawerModel(data: entries, hereID: nil)
        // a sent row opens its entry; a row that didn't send still retries (`DrawerModel.tap`)
        drawer.onOpen = { [weak self] row in self?.open(id: row.id) }
    }

    /// Pushes one entry's page (a drawer row, or the thread's "open this entry"); the drawer marks it "here".
    func open(id: String) {
        path.append(id)
    }

    /// The entry page's back: pops it, and the drawer's mark moves to the entry under it (none when the stack is empty).
    func back() {
        guard !path.isEmpty else { return }
        path.removeLast()
    }

    /// An entry was deleted from its page: the page pops, the warning haptic plays, and the drawer asks the server for
    /// its list again, so the entry is gone from the drawer (the thread already dropped it).
    func entryDeleted(id: String) {
        // the page may already have gone (a back swipe while the server was asked): only this entry's page leaves
        path.removeAll { $0 == id }
        deletes += 1
        reloading = Task { [drawer] in await drawer.load() }
    }

    /// The journal's drawer button.
    func openDrawer() {
        isDrawerOpen = true
    }

    func reloadDrawer() async {
        guard isDrawerOpen else { return }
        await drawer.load()
    }
}
