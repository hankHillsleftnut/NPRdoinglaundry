import Foundation
@testable import Retrospect
import Testing

/// "help improve retro": what the switch says is what the app does (contract 00 §5b).
struct UsageSharingTests {
    @Test("the switch's words: plain, lowercase, and honest about what is sent and what never is")
    func copy() {
        #expect(UsageSharingGroup.title == "help improve retro")
        #expect(UsageSharingGroup.subline == "sends which pages you open and which buttons you tap. never your words.")
        for words in [UsageSharingGroup.title, UsageSharingGroup.subline] {
            #expect(words == words.lowercased())
            #expect(!words.contains("\u{2014}"), "no em dash")
        }
    }

    @Test("the switch is on by default and stored on the phone under one key")
    func preference() {
        #expect(Platform.Diagnostics.UsagePreference.defaultValue)
        #expect(Platform.Diagnostics.UsagePreference.key == "diagnostics.helpImproveRetro")
    }
}

/// Which page is showing, recorded by id (RecordsScreen.swift).
@MainActor
struct RecordsScreenTests {
    typealias Screen = NewAppRoot.Screen

    @Test("the root's pages are reported by their closed-list ids; pages with nothing to count are not")
    func rootPages() {
        #expect(Screen.signIn(returning: false, endedByServer: false).reported == .signIn)
        #expect(Screen.signIn(returning: true, endedByServer: true).reported == .signIn)
        #expect(Screen.inviteGate.reported == .inviteGate)
        #expect(Screen.firstRun.reported == .firstRun)
        #expect(Screen.journal.reported == .journal)
        #expect(Screen.updateRequired.reported == .updateRequired)
        for quiet in [Screen.blank, .locked, .paused, .storeFailed] {
            #expect(quiet.reported == nil)
        }
    }

    @Test("a page change records the page left, then the page shown; the same page records nothing")
    func pageChanged() async throws {
        let environment = Platform.AppEnvironment.preview()
        let database = try Store.LocalDatabase.inMemory()
        await environment.diagnostics.attach(database)

        /// Each change lands on a task of its own: wait for one before the next, so the order is the test's.
        func rows(atLeast count: Int) async throws -> [Data] {
            var rows: [Data] = []
            for _ in 0 ..< 10000 where rows.count < count {
                await Task.yield()
                rows = try await environment.diagnostics.rows(in: .events).map(\.payload)
            }
            return rows
        }

        environment.pageChanged(to: .signIn)
        _ = try await rows(atLeast: 1)
        environment.pageChanged(from: .signIn, to: .signIn)
        environment.pageChanged(from: .signIn, to: .journal)
        let landed = try await rows(atLeast: 3)

        let expected = try [
            Platform.Diagnostics.Recorder.encode(.event(.screenShown(.signIn))),
            Platform.Diagnostics.Recorder.encode(.event(.screenLeft(.signIn))),
            Platform.Diagnostics.Recorder.encode(.event(.screenShown(.journal))),
        ]
        #expect(landed == expected)
    }
}
