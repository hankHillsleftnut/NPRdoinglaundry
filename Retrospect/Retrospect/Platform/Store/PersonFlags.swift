import Foundation
import GRDB

extension Store {
    /// What the invite screens ask about "you're in" (contract 01 §3: approved
    /// and not yet seen on this phone shows the moment; "begin" marks it seen).
    /// `AppEnvironment` and `PersonFlags` implement it; screens fake it.
    protocol YoureInSeenStoring: AnyObject {
        /// True once this person tapped "begin" on this phone; nil while it
        /// isn't known (no store open yet, or the store couldn't be read). The
        /// root waits on nil: it must not show the moment again, nor the journal.
        func youreInSeen() async -> Bool?
        /// "begin": marks it seen for this person. False when nothing was
        /// written (no store open, the stack closed, or the write failed).
        @discardableResult
        func markYoureInSeen() async -> Bool
    }

    /// Small per-person facts kept in the person's own database (`flags`, v4):
    /// erased with it on Log Out, deleted with its files when someone else
    /// signs in, kept when the server ends the session (DECISION 23 Oct). Never
    /// sent, never logged with a value. Keys are a closed list: no free strings.
    actor PersonFlags: YoureInSeenStoring {
        enum Key: String, CaseIterable, Sendable {
            case youreInSeen = "youre_in_seen"
            /// FR.b1: "begin" also starts the first run; the root routes on it (FR.b1.root), never on access alone.
            case firstRunStarted = "first_run_started"
            /// FR.b1: the first run ended on this phone; the root never shows it again.
            case firstRunDone = "first_run_done"
            /// FR.b5: the first episode's tease played (or was skipped); the paywall resumes on it.
            case teaseHeard = "tease_heard"
            /// J3: the journal's unfinished words (the value is the text), kept across an app kill.
            case journalDraft = "journal_draft"
            /// B20: the first-run page the person is on (the value is the step's name), so a relaunch, or the root
            /// rebuilding the first run under them, resumes exactly there.
            case firstRunStep = "first_run_step"
            /// App Review 5.1.2(i): the person agreed to the named outside companies being sent their data (the value is
            /// the version of the list agreed to; `set_at` is when). Asked again when the list's version changes.
            case aiConsent = "ai_consent"
        }

        fileprivate let database: LocalDatabase
        fileprivate let now: @Sendable () -> Date
        private let timeZone: TimeZone
        /// Set by the close path before the store is erased or handed on: from
        /// then on nothing is read or written, so a late "begin" can't land in
        /// an erased store.
        private var closed = false

        init(database: LocalDatabase, now: @escaping @Sendable () -> Date = Date.init, timeZone: TimeZone = .current) {
            self.database = database
            self.now = now
            self.timeZone = timeZone
        }

        /// Whether `key` is set. Throws when the store can't be read or is closed.
        func isSet(_ key: Key) throws -> Bool {
            guard !closed else { throw Closed() }
            return try database.writer.read { db in
                try Bool.fetchOne(db, sql: "SELECT 1 FROM flags WHERE key = ?", arguments: [key.rawValue]) ?? false
            }
        }

        /// Sets `key`; setting it again keeps the first time it was set.
        func set(_ key: Key) throws {
            guard !closed else { throw Closed() }
            let stamp = Backend.Coding.timestamp(now())
            try database.writer.write { db in
                try db.execute(
                    sql: "INSERT OR IGNORE INTO flags (key, value, set_at) VALUES (?, '1', ?)",
                    arguments: [key.rawValue, stamp]
                )
            }
        }

        /// The person's stack is closing: nothing more is read or written.
        func close() {
            closed = true
        }

        fileprivate var isClosed: Bool {
            closed
        }

        func youreInSeen() -> Bool? {
            try? isSet(.youreInSeen)
        }

        /// Where the first run stands on this phone (FR.b1.root): `started` by "begin", `done` on leaving it. The
        /// root routes on these two, never on access alone, so an existing member never sees the first run.
        struct FirstRun: Equatable, Sendable {
            var started: Bool
            var done: Bool
        }

        /// Both first-run flags, or nil while they can't be known (closed, or the store couldn't be read).
        func firstRun() -> FirstRun? {
            guard let started = try? isSet(.firstRunStarted), let done = try? isSet(.firstRunDone) else { return nil }
            return FirstRun(started: started, done: done)
        }

        /// "begin" also starts the first run. False when nothing was written.
        @discardableResult
        func markFirstRunStarted() -> Bool {
            (try? set(.firstRunStarted)) != nil
        }

        /// The first run ended on this phone: the root shows the journal from now on. False when nothing was written.
        @discardableResult
        func markFirstRunDone() -> Bool {
            (try? set(.firstRunDone)) != nil
        }

        /// The completion mark's local day; absent, unreadable and closed stores have no first day.
        func firstRunDoneDay() -> String? {
            guard !closed, let stamp = try? database.writer.read({ db in
                try String.fetchOne(db, sql: "SELECT set_at FROM flags WHERE key = ?", arguments: [Key.firstRunDone.rawValue])
            }), let date = Store.Timestamp.date(stamp) else { return nil }
            return Store.Outbox.day(of: date, in: timeZone)
        }

        /// FR.b5.tease: the tease ended. False when nothing was written.
        @discardableResult
        func markTeaseHeard() -> Bool {
            (try? set(.teaseHeard)) != nil
        }

        /// Whether the tease ended on this phone; nil when closed or unreadable.
        func teaseHeard() -> Bool? {
            try? isSet(.teaseHeard)
        }

        @discardableResult
        func markYoureInSeen() -> Bool {
            (try? set(.youreInSeen)) != nil
        }

        /// B20: the first-run step last shown on this phone; nil when none was kept, or the store is closed or unreadable.
        func firstRunStep() -> String? {
            guard !closed else { return nil }
            return try? database.writer.read { db in
                try String.fetchOne(db, sql: "SELECT value FROM flags WHERE key = ?", arguments: [Key.firstRunStep.rawValue])
            }
        }

        /// B20: keeps the first-run step now on screen (the newest replaces the last). False when nothing was written.
        @discardableResult
        func keepFirstRunStep(_ step: String) -> Bool {
            guard !closed else { return false }
            let stamp = Backend.Coding.timestamp(now())
            return (try? database.writer.write { db in
                try db.execute(
                    sql: "INSERT OR REPLACE INTO flags (key, value, set_at) VALUES (?, ?, ?)",
                    arguments: [Key.firstRunStep.rawValue, step, stamp]
                )
            }) != nil
        }

        /// App Review 5.1.2(i): the agreement to outside companies being sent this person's data, as kept on this phone.
        struct AIConsent: Equatable, Sendable {
            /// The version of the companies' list that was agreed to.
            let version: Int
            let agreedAt: Date
        }

        /// The agreement last kept; nil when there is none, or the store is closed or unreadable.
        func aiConsent() -> AIConsent? {
            guard !closed else { return nil }
            let key = Key.aiConsent.rawValue
            let kept = try? database.writer.read { db -> (String?, String?) in
                let value = try String.fetchOne(db, sql: "SELECT value FROM flags WHERE key = ?", arguments: [key])
                let stamp = try String.fetchOne(db, sql: "SELECT set_at FROM flags WHERE key = ?", arguments: [key])
                return (value, stamp)
            }
            guard let value = kept?.0, let version = Int(value), let stamp = kept?.1, let agreedAt = Store.Timestamp.date(stamp) else {
                return nil
            }
            return AIConsent(version: version, agreedAt: agreedAt)
        }

        /// "i agree": keeps the version agreed to and when (the newest replaces the last). False when nothing was written.
        @discardableResult
        func keepAIConsent(version: Int) -> Bool {
            guard !closed else { return false }
            let stamp = Backend.Coding.timestamp(now())
            return (try? database.writer.write { db in
                try db.execute(
                    sql: "INSERT OR REPLACE INTO flags (key, value, set_at) VALUES (?, ?, ?)",
                    arguments: [Key.aiConsent.rawValue, String(version), stamp]
                )
            }) != nil
        }

        struct Closed: Error {}
    }
}

/// J3: the unfinished journal lives in the flags table under its one key, its words as the value; the
/// same erase and hand-over rules as every flag. A closed store reads nothing and writes nothing.
extension Store.PersonFlags: Flows.JournalDraftStore {
    func journalDraft() -> String? {
        guard !isClosed else { return nil }
        return try? database.writer.read { db in
            try String.fetchOne(db, sql: "SELECT value FROM flags WHERE key = ?", arguments: [Key.journalDraft.rawValue])
        }
    }

    func keepJournalDraft(_ text: String) {
        guard !isClosed else { return }
        let stamp = Backend.Coding.timestamp(now())
        try? database.writer.write { db in
            try db.execute(
                sql: "INSERT OR REPLACE INTO flags (key, value, set_at) VALUES (?, ?, ?)",
                arguments: [Key.journalDraft.rawValue, text, stamp]
            )
        }
    }

    func clearJournalDraft() {
        guard !isClosed else { return }
        try? database.writer.write { db in
            try db.execute(sql: "DELETE FROM flags WHERE key = ?", arguments: [Key.journalDraft.rawValue])
        }
    }
}

/// The screens' door to the flag: the signed-in person's `PersonFlags`, or
/// "not known" and no write while no store is open. The flags object is read
/// once per call, so a call that spans an account change talks to the old,
/// closed object (nil / false), never to the next person's store.
extension Platform.AppEnvironment: Store.YoureInSeenStoring {
    func youreInSeen() async -> Bool? {
        guard let flags = personFlags else { return nil }
        return await flags.youreInSeen()
    }

    @discardableResult
    func markYoureInSeen() async -> Bool {
        guard let flags = personFlags else { return false }
        return await flags.markYoureInSeen()
    }
}
