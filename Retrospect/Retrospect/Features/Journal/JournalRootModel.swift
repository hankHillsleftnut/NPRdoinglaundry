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
    /// 24b review L1: a delete the server refused says so, calmly, over the stack (the entry stays where it was).
    var deleteNotice: RToastItem?

    static let deleteFailedLine = "couldn't delete that. it's still here."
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

    /// The journal's drawer button.
    func openDrawer() {
        isDrawerOpen = true
    }

    /// JR-4's "delete it": the page goes back at once; the delete runs, and a refusal says so.
    func delete(id: String) {
        back()
        Task { [journal] in
            if case .failed = await journal.delete(id: id) {
                deleteNotice = RToastItem(message: Self.deleteFailedLine, symbol: "exclamationmark.circle")
            }
            await reloadDrawer()
        }
    }

    func reloadDrawer() async {
        guard isDrawerOpen else { return }
        await drawer.load()
    }
}
