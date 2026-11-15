//
//  JournalThreadSource.swift
//  B.journal-messages (change 5 · F82 F85): what Retro says in the journal thread, after each of your messages.
//  Today it comes from the journal data: Retro's real reply when one came (F32), else its short acknowledgement,
//  only once the message is sent; "" is a silent reply. The threads backend (change 6, built separately) will
//  answer through this same seam; nothing on the page changes when it does.
//
import Foundation

extension Flows {
    @MainActor
    protocol JournalThreadSource {
        /// Retro's words after this message, or nil when it hasn't answered (or never will); "" says nothing.
        func retroWords(for entry: Journal.Entry) -> String?
    }

    /// Today's source: the journal data's reply or acknowledgement for a sent message.
    @MainActor
    struct EntriesThreadSource: JournalThreadSource {
        let data: any JournalData

        func retroWords(for entry: Journal.Entry) -> String? {
            guard entry.delivery == .sent, let id = entry.clientEntryId else { return nil }
            return data.retroLine(for: id)
        }
    }
}
