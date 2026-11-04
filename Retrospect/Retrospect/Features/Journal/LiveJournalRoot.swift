//
//  LiveJournalRoot.swift
//  APP-ROOT: where the journal (JR-1) is mounted on the person's own data. It hands the page the live
//  journal the platform built for them on sign-in (nil for the moment between sign-in and the store opening,
//  when the page shows its empty canvas) and the person's local day, read again whenever the app comes back
//  or the clock changes, which builds a new page and a new load so yesterday never stays up as "today".
//  Coming back on the same day refreshes the live journal in place instead (P09.live, `LiveJournalData.refresh`).
//  The drawer button opens the drawer (JR-3) on the person's real entries (`JournalRootModel`); its foot opens
//  the account page, the one place to sign out. A drawer row, or the thread's "open this entry", pushes
//  JR-4 over the drawer (JR.live.entry).
//
import SwiftUI

struct LiveJournalRoot: View {
    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.scenePhase) private var scenePhase
    @State private var today = Self.day()

    var body: some View {
        content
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

    @ViewBuilder private var content: some View {
        if let journal = platform.journalData {
            // a new person (a new journal object) is a new model: never the last person's drawer
            LiveJournalMount(journal: journal, today: today)
                .id(ObjectIdentifier(journal))
        } else {
            // the moment between sign-in and the store opening: the page's empty canvas
            JournalPageContainer(today: today, openDrawer: nil)
        }
    }

    /// The person's local day, `YYYY-MM-DD`: the same day the repository asks the server for.
    static func day(now: Date = Date(), timeZone: TimeZone = .current) -> String {
        Store.Outbox.day(of: now, in: timeZone)
    }
}

/// The journal with its drawer (JR-3) behind it, for one person. Owns that person's `JournalRootModel`.
private struct LiveJournalMount: View {
    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var model: JournalRootModel
    let journal: LiveJournalData
    let today: String

    init(journal: LiveJournalData, today: String) {
        self.journal = journal
        self.today = today
        _model = State(initialValue: JournalRootModel(journal: journal))
    }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            DrawerHost(isOpen: $model.isDrawerOpen) { onHomeIndicator in
                DrawerPage(model: model.drawer, onHomeIndicator: onHomeIndicator) { [model] in model.openAccount() }
            } journal: {
                JournalPageContainer(
                    today: today,
                    openDrawer: { [model] in model.openDrawer() },
                    openEntry: { [model] in model.open(id: $0.id) }
                )
                .environment(\.openAccount, { [model] in model.openAccount() })
                .environment(\.journalData, journal)
                // the person's player (C26.1): built with their journal, unloaded and dropped on sign-out
                .environment(\.playback, platform.playback)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { id in
                // read-only on live data: a save that never reached the server would lose the person's words
                // (edit arrives with JR.edit-delete)
                EntryScreen(id: id, data: model.entries, capabilities: EntryCapabilities(), back: model.back)
                    .toolbar(.hidden, for: .navigationBar)
            }
        }
        .fullScreenCover(isPresented: $model.accountShown) {
            LiveAccountPage { model.accountShown = false }
        }
    }
}
