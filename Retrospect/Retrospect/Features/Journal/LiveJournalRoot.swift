//
//  LiveJournalRoot.swift
//  APP-ROOT: where the journal (JR-1) is mounted on the person's own data. It hands the page the live
//  journal the platform built for them on sign-in (nil for the moment between sign-in and the store opening,
//  when the page shows its empty canvas) and the person's local day, read again whenever the app comes back
//  or the clock changes, which builds a new page and a new load so yesterday never stays up as "today".
//  Coming back on the same day refreshes the live journal in place instead (P09.live, `LiveJournalData.refresh`).
//  The drawer button opens the account page (the one place to sign out) until the drawer (JR-3) is mounted.
//
import SwiftUI

struct LiveJournalRoot: View {
    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Self.day()
    @State private var account = AccountPresenter()
    @State private var doneDay: String?
    @State private var tease: TeaseModel?
    /// Set by the tab shell: false while another tab is up, so the first-home player collapses (FR.b7b.shell).
    @Environment(\.shellTab) private var shellTab
    var celebrate = false

    var body: some View {
        @Bindable var account = account
        Group {
            if let recap = Self.firstHomeRecap(doneDay: doneDay, today: today, answers: platform.firstRun?.kept ?? [:]) {
                FirstHomePage(
                    recap: recap, celebrate: celebrate, today: today,
                    canPlay: canPlay, openDrawer: { [account] in account.isShown = true },
                    makePlayer: makePlayer, isShown: !account.isShown && shellTab.isShown
                )
            } else {
                JournalPageContainer(today: today, openDrawer: { [account] in account.isShown = true })
            }
        }
        .environment(\.journalData, platform.journalData)
        // the person's player (C26.1): built with their journal, unloaded and dropped on sign-out
        .environment(\.playback, platform.playback)
        .fullScreenCover(isPresented: $account.isShown) {
            // a cover is its own presentation: the shell's sheet host can't reach it, so sign-out's sheet needs its own host
            LiveAccountPage { account.isShown = false }
                .environment(\.rSheetHostAbove, false)
        }
        .task(id: platform.personFlags.map { ObjectIdentifier($0) }) {
            doneDay = nil
            let day = await platform.personFlags?.firstRunDoneDay()
            guard !Task.isCancelled else { return }
            if day == today {
                await platform.person?.firstEpisode.refresh()
            }
            guard !Task.isCancelled else { return }
            doneDay = day
        }
        .onDisappear {
            tease?.pageLeft()
            tease = nil
            platform.playback?.unload()
        }
        .onChange(of: scenePhase) { _, phase in
            guard phase == .active else { return }
            let day = Self.day()
            if day == today {
                // the same day: look at the server again (at most once a minute; the page stays as it is)
                let data = platform.journalData
                Task { await data?.refresh() }
            } else {
                today = day
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            today = Self.day()
        }
    }

    static func firstHomeRecap(doneDay: String?, today: String, answers: [Flows.QuestionKey: String]) -> SetupRecap? {
        doneDay == today ? SetupRecap.make(answers: answers) : nil
    }

    private var canPlay: Bool {
        guard platform.playback != nil, case .ready = platform.person?.firstEpisode.state else { return false }
        return true
    }

    private func makePlayer(onCollapse: @escaping () -> Void) async -> PlayerSheetModel? {
        guard let person = platform.person, let playback = platform.playback,
              case let .ready(item, title, _) = person.firstEpisode.state else { return nil }
        let model = TeaseModel(
            episodeID: item.id, title: title, podcasts: person.podcastsData,
            playback: playback, limit: nil, onEnded: onCollapse
        )
        tease = model
        await model.load()
        guard !Task.isCancelled, platform.person === person else {
            model.pageLeft()
            playback.unload()
            return nil
        }
        return model.sheet
    }

    /// The person's local day, `YYYY-MM-DD`: the same day the repository asks the server for.
    static func day(now: Date = Date(), timeZone: TimeZone = .current) -> String {
        Store.Outbox.day(of: now, in: timeZone)
    }
}

/// Whether the account page is up. A class, so the journal's drawer button (built once with the page) always
/// reaches the same state.
@MainActor @Observable
final class AccountPresenter {
    var isShown = false
}
