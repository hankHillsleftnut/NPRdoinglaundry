//
//  LookThrottle.swift
//  A7, A14 (perf audit, 16 Nov): a tab that looks at the server each time it is shown, or each time the app comes
//  back, looks at most once a minute, the journal's own rule (`LiveJournalData.refreshInterval`). Swiping between
//  tabs used to send a request per show. A look that brought nothing to keep (offline, a failure, cancelled when the
//  tab was left) is forgotten, so the next show looks again at once; the page's own "try again" never comes here.
//
import Foundation

@MainActor
final class LookThrottle {
    static let interval: TimeInterval = LiveJournalData.refreshInterval

    /// Whose page the last look was for. Weak: another person's data is another owner, even at a reused address.
    private weak var owner: AnyObject?
    private var last: Date?
    private let now: () -> Date

    init(now: @escaping () -> Date = { Date() }) {
        self.now = now
    }

    /// True when a look is due for `owner`'s page (the first, another owner's, a minute on, or the clock set
    /// back); the look counts as begun now.
    func begin(for owner: AnyObject) -> Bool {
        let time = now()
        if self.owner === owner, let last {
            let since = time.timeIntervalSince(last)
            if since >= 0, since < Self.interval {
                return false
            }
        }
        self.owner = owner
        last = time
        return true
    }

    /// The look brought nothing to keep: the next one is due at once.
    func forget() {
        last = nil
    }
}
