//
//  EntryDrawnModel.swift
//  V2.journal J2b (dark) · JR-4's drawn parts, built ahead of their doors (J-19, founder "all the code
//  ready"): "edit" and the editing bar (N8R-0, BE1.5b), "what i took from this" with "not right"
//  (N51-0, N7R-0, N9D-0, BE1.7) and "delete entry" with its dialog (NAB-0, BE1.5b). The page shows them
//  only where `EntryCapabilities` turns them on: the live journal has delete on (JR.edit-delete.a), the
//  rest stays off; the launcher's `drawn-*` states turn them all on. Delete asks the entry's data owner
//  and pops only on `.done`; on sample data "not right" strikes the claim and notes it, save keeps the
//  new words, delete drops the sample entry.
//
import Foundation
import Observation

/// One thing Retro took from an entry (Paper c:took-row: claim E35-0, noted E3C-0).
struct TookClaim: Identifiable, Equatable, Sendable {
    let id: String
    let words: String
    /// "not right" was said: struck through, "✓ noted".
    var noted = false
}

/// What the took section says, by where the entry stands.
enum TookSection: Equatable, Sendable {
    /// Retro read it and took these (N51-0).
    case claims([TookClaim])
    /// Sent, not read yet (N7R-0).
    case notReadYet
    /// Still on the phone (N9D-0).
    case notSentYet

    /// The quiet line in place of claims.
    var line: String? {
        switch self {
        case .claims: nil
        case .notReadYet: "retro hasn't read this yet. it will in a minute."
        case .notSentYet: "nothing yet. retro reads it once it sends."
        }
    }

    static func forStanding(_ standing: EntryPageModel.Standing, claims: [TookClaim]) -> TookSection {
        switch standing {
        case .read: .claims(claims)
        case .sent: .notReadYet
        case .waiting, .notSent: .notSentYet
        }
    }
}

@MainActor
@Observable
final class EntryDrawnModel {
    /// What the launcher opens the page on (`drawn-editing`, `drawn-deleteDialog`).
    enum Start: Equatable, Sendable {
        case rest, editing, deleteDialog
    }

    static let dialogTitle = "delete this entry?"
    /// What a delete removes, and under it what Retro keeps (F265/F279: the brain's tombstone keeps the gist, the
    /// time and the reason, never the words).
    static let dialogLine = dialogRemoves + "\n" + dialogRemembers
    static let dialogRemoves = "this removes it and what retro learned only from it. past briefs and episodes stay as they are. it can't be undone."
    static let dialogRemembers = "retro will remember you removed this."
    static let dialogConfirm = "delete it"
    static let deleteFailedLine = "couldn't delete · try again"
    static let deleteOfflineLine = "you're offline · delete it when you're back"
    static let editingNote = "retro reads it again when you save"
    static let tookTitle = "what i took from this"

    /// The edit: the draft is filled once, when editing starts (REntryEdit).
    var edit = REntryEdit()
    /// The words kept by the last save; nil until a save (the entry's own words show).
    private(set) var savedWords: String?
    var showsDelete = false
    private(set) var claims: [TookClaim]
    /// Bumped on "not right", for the page's haptic. (Delete's success haptic plays on the host
    /// that survives the pop.)
    private(set) var notedCount = 0
    /// The delete went through: "delete it" does nothing more.
    private(set) var hasDeleted = false
    /// A delete is on its way to the server; a second "delete it" sends nothing.
    private(set) var inFlight = false
    /// Why the last delete didn't happen: one line under the words, and the page stays.
    private(set) var deleteNote: DeleteNote? {
        didSet {
            if deleteNote != nil {
                noteCount += 1
            }
        }
    }

    /// Bumped each time a delete note is set (even the same one again), so VoiceOver reads it every time.
    private(set) var noteCount = 0

    enum DeleteNote: Equatable, Sendable {
        /// The server refused or couldn't be reached.
        case failed
        /// The phone has no connection: nothing was asked.
        case offline

        var line: String {
            switch self {
            case .failed: EntryDrawnModel.deleteFailedLine
            case .offline: EntryDrawnModel.deleteOfflineLine
            }
        }
    }

    var deleteFailed: Bool {
        deleteNote == .failed
    }

    let start: Start
    @ObservationIgnored private var started = false
    @ObservationIgnored private let onDelete: () -> Void
    /// Asks the entry's data owner to delete it; the page goes back only when this says `.done`.
    @ObservationIgnored private let delete: () async -> Flows.Journal.WriteOutcome
    /// Whether the phone has no connection: a delete is not offered then (it can't be queued).
    @ObservationIgnored private let isOffline: () -> Bool
    /// Hands a save to the entry's data owner, so the words outlive this page (reopened, they're there).
    @ObservationIgnored private let onSave: (String) -> Void

    init(
        claims: [TookClaim],
        start: Start = .rest,
        savedWords: String? = nil,
        onSave: @escaping (String) -> Void = { _ in },
        delete: @escaping () async -> Flows.Journal.WriteOutcome = { .done },
        isOffline: @escaping () -> Bool = { false },
        onDelete: @escaping () -> Void
    ) {
        self.claims = claims
        self.start = start
        self.savedWords = savedWords
        self.onSave = onSave
        self.delete = delete
        self.isOffline = isOffline
        self.onDelete = onDelete
    }

    /// The words the page shows: the last save's, else the entry's.
    func words(_ entryWords: String) -> String {
        savedWords ?? entryWords
    }

    /// Opens the page in the launcher's state, once, after the entry has loaded.
    func applyStart(words: String) {
        guard !started else { return }
        started = true
        switch start {
        case .rest: break
        case .editing: beginEdit(from: words)
        case .deleteDialog: showsDelete = true
        }
    }

    // MARK: edit

    func beginEdit(from words: String) {
        edit.begin(from: words)
    }

    func cancelEdit() {
        edit.cancel()
    }

    /// Save is lit only once the words changed and aren't empty.
    func canSave(from words: String) -> Bool {
        let draft = edit.draft.trimmingCharacters(in: .whitespacesAndNewlines)
        return !draft.isEmpty && draft != words.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func save() {
        let kept = edit.save().trimmingCharacters(in: .whitespacesAndNewlines)
        if !kept.isEmpty {
            savedWords = kept
            onSave(kept)
        }
    }

    // MARK: took

    func section(for standing: EntryPageModel.Standing) -> TookSection {
        TookSection.forStanding(standing, claims: claims)
    }

    /// "not right": the claim is struck and noted (once).
    func notRight(_ id: String) {
        guard let index = claims.firstIndex(where: { $0.id == id }), !claims[index].noted else { return }
        claims[index].noted = true
        notedCount += 1
    }

    // MARK: delete

    /// While the dialog asks, the page behind it is out of VoiceOver's reach (the dialog is modal).
    var hidesPageFromVoiceOver: Bool {
        showsDelete
    }

    /// "delete entry": the dialog, unless the phone is offline (a delete can't be queued, so the irreversible
    /// question isn't asked just to fail) or one is already on its way.
    func askDelete() {
        guard !inFlight, !hasDeleted else { return }
        if isOffline() {
            deleteNote = .offline
            return
        }
        deleteNote = nil
        showsDelete = true
    }

    func keep() {
        showsDelete = false
    }

    /// "delete it": the dialog closes and the server is asked. Only `.done` takes the page back (SCREEN-MAP row 65:
    /// pop, J-16), once; a refusal keeps the entry and says so under the words. A second tap while one is on its way
    /// sends nothing.
    func confirmDelete() async {
        guard !hasDeleted, !inFlight else { return }
        inFlight = true
        showsDelete = false
        deleteNote = nil
        let outcome = await delete()
        inFlight = false
        switch outcome {
        case .done, .queued:
            hasDeleted = true
            onDelete()
        case let .failed(failure):
            // "offline" only when the phone is: a long forget can time out while online, and a retry then succeeds
            deleteNote = failure.kind == .network && isOffline() ? .offline : .failed
        }
    }
}
