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

    @Test("the root reports its own pages; the gate, the first run and the shell say what they show themselves")
    func rootPages() {
        #expect(Screen.signIn(returning: false, endedByServer: false).reported == .signIn)
        #expect(Screen.signIn(returning: true, endedByServer: true).reported == .signIn)
        #expect(Screen.updateRequired.reported == .updateRequired)
        for elsewhere in [Screen.inviteGate, .firstRun, .journal, .blank, .locked, .paused, .storeFailed] {
            #expect(elsewhere.reported == nil)
        }
    }

    @Test("every step of the first run has an id of its own, so we can see which page people give up on")
    func firstRunSteps() {
        let steps = LiveFirstRunHost.Step.allCases
        let ids = steps.map(\.reported)
        #expect(!ids.contains(.firstRun), "no step falls back to the one id that hides where")
        #expect(Set(ids).count == steps.count)
        #expect(ids.allSatisfy { $0.rawValue.hasPrefix("first_run.") })
        #expect(LiveFirstRunHost.Step.questionsRest.reported == .firstRunQuestionsRest)
        #expect(LiveFirstRunHost.Step.gettingReady.reported == .firstRunGettingReady)
        #expect(LiveFirstRunHost.Step.paywall.reported == .firstRunPaywall)
        #expect(LiveFirstRunHost.Step.snakeCase("questionsRest") == "questions_rest")
    }

    @Test("every tab has its id, the brief is a page and the player is a sheet")
    func shellPages() {
        #expect(RTab.allCases.map(\.reported) == [.journal, .podcasts, .goals, .you])
        #expect(AppSheet.brief(id: nil).reportedPage == .brief && AppSheet.brief(id: nil).reportedSheet == nil)
        #expect(AppSheet.episode(id: "e1").reportedSheet == .player && AppSheet.episode(id: "e1").reportedPage == nil)
        #expect(AppSheet.share.reportedPage == nil && AppSheet.share.reportedSheet == nil)
    }

    @Test("a control that matters is recorded on the page showing now, by id")
    func tapped() async throws {
        let database = try Store.LocalDatabase.inMemory()
        let recorder = Platform.Diagnostics.Recorder(database: database, log: Platform.Log.Recorder())
        await recorder.tapped(.signInGoogle, fallback: .signIn)
        await recorder.record(.event(.screenShown(.firstRunConnect)))
        await recorder.tapped(.sourceConnect, fallback: .settings)

        let rows = try await recorder.rows(in: .events).map(\.payload)
        #expect(try rows == [
            Platform.Diagnostics.Recorder.encode(.event(.controlTapped(.signInGoogle, on: .signIn))),
            Platform.Diagnostics.Recorder.encode(.event(.screenShown(.firstRunConnect))),
            Platform.Diagnostics.Recorder.encode(.event(.controlTapped(.sourceConnect, on: .firstRunConnect))),
        ])
    }

    @Test("every page has a plain name for the note's line, and none is the catch-all except the old screens")
    func plainNames() {
        for page in Platform.Diagnostics.Screen.allCases where !page.rawValue.hasPrefix("legacy.") {
            #expect(SaySomethingCopy.name(of: page) != "the app", "\(page.rawValue)")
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
