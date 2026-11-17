//
//  OldRootServices.swift
//  A16, A17 (perf audit, 16 Nov): the old home's services, built only when the old home is what runs.
//  `GoogleDocsService.shared` restores a Google sign-in over the network the moment it is made, and
//  `ScreenTimeService.shared` decodes the App Group's summaries on the main thread and starts a 300 s timer whose
//  every tick re-evaluated the app's root. The new root uses neither, so under it they are never created.
//

import Combine
import Foundation

final class OldRootServices: ObservableObject {
    let google: GoogleDocsService?
    let screenTime: ScreenTimeService?
    private var watching: Set<AnyCancellable> = []

    @MainActor
    init(active: Bool) {
        google = active ? GoogleDocsService.shared : nil
        screenTime = active ? ScreenTimeService.shared : nil
        // the root reads `isConnected` and the backfill state through this object, so their changes are passed on
        google?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &watching)
        screenTime?.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }.store(in: &watching)
    }
}
