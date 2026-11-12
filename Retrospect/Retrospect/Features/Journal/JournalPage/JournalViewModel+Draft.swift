//
//  JournalViewModel+Draft.swift
//  P09 JR-1, J2 and J3: the writing page's way out and the unfinished words. "discard" asks first when
//  there are words (an empty page just closes); the draft is kept in the person's own store as it
//  changes (after a short pause) and at once when the app leaves, read back into the bar on the next
//  page, and forgotten on done or discard. Nothing here is logged: the words are the person's own.
//
import Foundation

extension JournalViewModel {
    /// The discard's confirm (J3).
    static let discardTitle = "discard this journal?"
    static let discardLine = "these words won't be kept. this can't be undone."

    /// The page's "discard" ("close" while empty): with words, the confirm comes up first.
    func askDiscard() {
        if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            discard()
        } else {
            confirmingDiscard = true
        }
    }

    /// Throws the words away and closes the page; the kept draft goes with them.
    func discard() {
        confirmingDiscard = false
        draft = ""
        pageOpen = false
        writeDraft("", after: nil)
    }

    /// Reads the kept draft back into an empty box, once per page. The page stays closed: the words wait
    /// in the bar, and a tap opens them.
    func restoreDraft() async {
        guard !draftRestored else { return }
        let kept = await drafts?.journalDraft()
        draftRestored = true
        if draft.isEmpty, let kept, !kept.isEmpty {
            draft = kept
        }
    }

    /// The page calls this when the draft changes: kept after a short pause, so typing isn't a write per key.
    func noteDraft() {
        guard draftRestored else { return }
        writeDraft(draft, after: Self.draftPause)
    }

    /// Keeps the draft now (the app is leaving the foreground).
    func keepDraftNow() {
        guard draftRestored else { return }
        writeDraft(draft, after: nil)
    }

    /// Waits for the last write to finish, for tests.
    func draftWritten() async {
        await draftWrite?.value
    }

    static let draftPause: Duration = .milliseconds(400)

    /// Keeps `text` (forgets the draft when it's only blank), after `delay`. A newer write cancels a waiting
    /// one, and each write runs after the one before, so the store always ends on the newest words.
    func writeDraft(_ text: String, after delay: Duration?) {
        guard let drafts else { return }
        let previous = draftWrite
        if draftWriteWaits {
            // a write still in its pause is superseded; one already due (done, discard, leaving) always runs
            previous?.cancel()
        }
        draftWriteWaits = delay != nil
        draftWrite = Task {
            if let delay {
                try? await Task.sleep(for: delay)
            }
            await previous?.value
            guard !Task.isCancelled else { return }
            if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                await drafts.clearJournalDraft()
            } else {
                await drafts.keepJournalDraft(text)
            }
        }
    }

    /// The draft after a send that saved nothing: the failed words, then whatever was typed
    /// while it was on its way. Neither is dropped.
    static func restored(failed: String, typed: String) -> String {
        if typed.isEmpty {
            return failed
        }
        let words = failed.trimmingCharacters(in: .whitespacesAndNewlines)
        return words.isEmpty ? typed : words + " " + typed
    }
}
