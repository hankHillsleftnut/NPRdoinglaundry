import Foundation

extension Store {
    /// 24b (change 6 · F120): what the outbox learned from the threads doors, for the journal to read. In memory and
    /// per person: the thread each sent message landed in, and whether the server has threads at all. Nothing in it
    /// is the person's words.
    ///
    /// Before migration 041 is on the server every thread door answers `upstream_unavailable`: the outbox then
    /// sends the same entry the old way (`POST /v2/entries`, same key) and the journal behaves as it did before
    /// threads, with no error shown. A later look at the threads (`GET /v2/threads` answering) turns them back on.
    final class ThreadLedger: @unchecked Sendable {
        /// Where one message landed.
        struct Landing: Sendable, Equatable {
            let threadID: String
            /// The message is its thread's first.
            let startsThread: Bool
            /// The thread began after a long gap or a change of topic: the page draws its quiet divider.
            let drawsDivider: Bool
        }

        private let lock = NSLock()
        private var unavailable = false
        private var landings: [String: Landing] = [:]

        init() {}

        /// Sends go to the threads door first (until it says threads aren't there).
        var usesThreads: Bool {
            lock.withLock { !unavailable }
        }

        /// The server answered that it has no threads yet (041 not applied).
        func markUnavailable() {
            lock.withLock { unavailable = true }
        }

        /// The threads door answered.
        func markAvailable() {
            lock.withLock { unavailable = false }
        }

        func note(_ landing: Landing, for messageID: String) {
            lock.withLock { landings[messageID.lowercased()] = landing }
        }

        /// Where the message with this id landed, when it was sent to the threads door from this phone.
        func landing(for messageID: String) -> Landing? {
            lock.withLock { landings[messageID.lowercased()] }
        }

        func forget(_ messageID: String) {
            _ = lock.withLock { landings.removeValue(forKey: messageID.lowercased()) }
        }
    }
}
