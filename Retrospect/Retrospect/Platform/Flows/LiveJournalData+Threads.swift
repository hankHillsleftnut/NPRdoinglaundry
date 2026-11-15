//
//  LiveJournalData+Threads.swift
//  24b (K7, change 6): deleting one of your messages. The entry's door deletes it and everything Retro took from it;
//  with threads, the server also sweeps Retro's replies that quoted it. The phone drops its own copy, forgets the
//  message's thread state, and looks at today and the threads again, so a reply that cited it is gone from the page.
//
import Foundation

extension LiveJournalData {
    /// Deletes a sent entry. `.done` once the server has it gone (a `not_found` is gone too); `.failed` leaves
    /// everything as it was. An entry still on the phone can't be deleted here.
    func delete(id: String) async -> Journal.WriteOutcome {
        guard !stopped else { return .failed(.signedOut) }
        guard case let .success(found) = await entry(id: id), found.delivery == .sent else { return .failed(Flows.Failure(.unknown)) }
        let entry = found
        guard let serverID = await serverID(of: entry) else {
            return .failed(stopped ? .signedOut : Flows.Failure(.unknown))
        }
        do {
            try await repository.delete(serverID: serverID)
        } catch let failure as Backend.Failure where failure.kind == .notFound {
            // the contract: a not_found on a delete is gone (an earlier delete the phone never heard about)
        } catch let failure as Backend.Failure {
            return .failed(failure.flowFailure)
        } catch {
            return .failed(stopped ? .signedOut : Flows.Failure(.unknown))
        }
        guard !stopped else { return .done }
        await repository.dropSent(localID: entry.clientEntryId, serverID: serverID)
        // what quoted it leaves the page now, not on the next look (review M2): the thread's replies and the old door's
        let gone = Set([serverID, entry.clientEntryId].compactMap { $0?.lowercased() })
        threads?.forget(entry)
        silenceReplies(citing: gone)
        server = server?.filter { $0.id != entry.id && $0.serverId != serverID }
        publish()
        await lookAgainAfterDelete()
        return .done
    }

    /// The entry's id on the server: known from today's list, else today's list asked again (a message sent to the
    /// threads door keeps only the phone's own id until the list brings the entry's).
    private func serverID(of entry: Journal.Entry) async -> String? {
        if let id = entry.serverId {
            return id
        }
        guard let fresh = try? await repository.refreshToday(day: repository.localDay()), !stopped else { return nil }
        return fresh.first { $0.id == entry.id }?.serverId
    }

    /// Today and the threads again: what the server swept (the replies that quoted the entry) leaves the page.
    private func lookAgainAfterDelete() async {
        let loadDay = await repository.localDay()
        if let fresh = try? await repository.refreshToday(day: loadDay), !stopped {
            server = fresh
            publish()
        }
        guard !stopped else { return }
        await threads?.refresh(covering: today.value ?? [])
    }
}
