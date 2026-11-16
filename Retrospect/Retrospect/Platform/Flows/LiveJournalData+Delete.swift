//
//  LiveJournalData+Delete.swift
//  JR.edit-delete.a: deleting one sent entry from its page. The server forgets it first (and with it what
//  Retro learned only from it); the phone lets go of it only after that: its row, the outbox row that sent it
//  (which still holds its words), its place in today's thread and in every kept copy of a day's list.
//
import Foundation

extension LiveJournalData {
    /// Deletes a sent entry on the server (which forgets what Retro took from it) and then on the phone. Nothing
    /// changes here until the server has said yes: a refusal leaves the entry where it was. An entry that is only
    /// on the phone has no server copy and is refused without a request (`.invalid`); offline is refused too (no queue).
    /// Only the contract's `not_found` is "gone already", and only for the server's own id: an id the phone can't
    /// tie to a server copy is looked up first. An answer that was lost on the way is checked with one read: if the
    /// server no longer has the entry the delete worked.
    func delete(id: String) async -> Journal.WriteOutcome {
        guard !stopped else { return .failed(Flows.Failure(.signedOut)) }
        guard isOnline else { return .failed(Flows.Failure(.network)) }
        let target: DeleteTarget
        switch await deleteTarget(for: id) {
        case let .success(found): target = found
        case let .failure(failure): return .failed(failure)
        }
        // the person signed out while the entry was looked up: no DELETE goes out for them
        guard !stopped else { return .failed(Flows.Failure(.signedOut)) }
        if let refusal = await forgetOnServer(target.serverID) {
            return .failed(refusal)
        }
        verifiedDeleteTargets[id] = nil
        if let localID = target.localID {
            // a reply still being asked for would send the deleted words again
            cancelReply(for: localID)
        }
        guard !stopped else { return .done }
        do {
            try await repository.removeRow(serverID: target.serverID, localID: target.localID)
        } catch {
            // the server has forgotten it but this phone could not say so: a second try finds it gone and finishes
            return .failed(Flows.Failure(.unknown))
        }
        let (serverID, localID) = (target.serverID, target.localID)
        deletedIDs.insert(serverID)
        if let localID {
            deletedIDs.insert(localID)
        }
        server = server?.filter { $0.serverId != serverID && $0.id != serverID && ($0.clientEntryId == nil || $0.clientEntryId != localID) }
        rows.removeAll { $0.serverID == serverID || $0.localID == localID }
        // 24b: what quoted it leaves the page now, not on the next look (review M2): the thread's replies and the old door's
        threads?.forget(serverID: serverID, localID: localID)
        silenceReplies(citing: Set([serverID, localID].compactMap { $0?.lowercased() }))
        publish()
        // today as the server now has it, off the caller's path: the page is already gone from the thread. An earlier
        // delete's look is cancelled first, so `stop()` always holds the only one still running.
        afterDelete?.cancel()
        afterDelete = Task { [weak self] in await self?.refreshAfterDelete() }
        return .done
    }

    /// The entry a delete is about: its id on the server, and the id the app sent it under if it has one.
    struct DeleteTarget {
        let serverID: String
        let localID: String?
    }

    /// Which server entry `id` stands for, or why it can't be deleted (no request has been sent yet).
    private func deleteTarget(for id: String) async -> Result<DeleteTarget, Flows.Failure> {
        let row = await repository.row(id: id)
        let known = today.value?.first { $0.id == id || $0.serverId == id }
        guard !stopped else { return .failure(Flows.Failure(.signedOut)) }
        if let row, row.syncState != .sent {
            return .failure(Flows.Failure(.invalid))
        }
        if row == nil, let known, known.serverId == nil {
            return .failure(Flows.Failure(.invalid))
        }
        if let serverID = row?.serverID ?? known?.serverId {
            return .success(DeleteTarget(serverID: serverID, localID: row?.localID ?? known?.clientEntryId))
        }
        // looked up by an earlier try whose answer was lost: that server id is verified, and its not_found is "gone"
        if let verified = verifiedDeleteTargets[id] {
            return .success(verified)
        }
        // not on this phone and not in today's thread: ask the server who this is, so a client id is never
        // sent as a server id (its 404 would read as "gone")
        do {
            let found = try await repository.fetchEntry(id: id)
            guard let serverID = found.serverId else { return .failure(Flows.Failure(.invalid)) }
            let target = DeleteTarget(serverID: serverID, localID: found.clientEntryId)
            verifiedDeleteTargets[id] = target
            return .success(target)
        } catch let failure as Backend.Failure {
            return .failure(stopped ? Flows.Failure(.signedOut) : failure.flowFailure)
        } catch {
            return .failure(Flows.Failure(.unknown))
        }
    }

    /// Asks the server to forget the entry: nil when it is gone (it said so, or said the contract's `not_found`, or
    /// a lost answer was followed by a read that finds it gone), else why not.
    private func forgetOnServer(_ serverID: String) async -> Flows.Failure? {
        switch await repository.deleteEntry(id: serverID) {
        case .gone:
            return nil
        case let .refused(failure):
            return stopped ? Flows.Failure(.signedOut) : failure.flowFailure
        case let .unsure(failure):
            guard !stopped else { return Flows.Failure(.signedOut) }
            return await repository.isGone(serverID: serverID) ? nil : failure.flowFailure
        }
    }

    /// Looks at today again after a delete; a failed look changes nothing (the entry is already off the page and the kept copy).
    private func refreshAfterDelete() async {
        let refreshDay = await repository.localDay()
        if let fresh = try? await repository.refreshToday(day: refreshDay), isCurrent(refreshDay) {
            server = fresh
            publish()
        }
        // 24b: the threads again, so a reply the server swept (it quoted the entry) leaves the page
        guard !stopped else { return }
        await threads?.refresh(covering: today.value ?? [])
    }
}
