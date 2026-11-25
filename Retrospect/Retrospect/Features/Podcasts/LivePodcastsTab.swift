//
//  LivePodcastsTab.swift
//  PC.live.tab · the podcasts tab on the person's real library. It reads the data the platform built for
//  the signed-in person (`platform.person?.podcastsData`) and keeps one `PodcastsModel` for that stack, so a
//  re-render never restarts the load and one person's library never shows for the next. While there is no
//  person (between sign-in and the store opening) it shows the canvas. The page itself never goes blank in
//  Release: see `PodcastsPage.releaseFallback`.
//
import SwiftUI

struct LivePodcastsTab: View {
    /// One model per data stack: the same stack gives the same model, another stack a new one.
    @MainActor
    final class Models {
        private var owner: ObjectIdentifier?
        private var held: PodcastsModel?

        func model(for data: (any Flows.PodcastsData)?) -> PodcastsModel? {
            guard let data else {
                owner = nil
                held = nil
                return nil
            }
            let id = ObjectIdentifier(data)
            if let held, owner == id {
                return held
            }
            let model = PodcastsModel(data: data)
            owner = id
            held = model
            return model
        }
    }

    @Environment(Platform.AppEnvironment.self) private var platform
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.shellTab) private var shellTab
    @State private var models = Models()
    @State private var looks = ComingBack()

    /// A14: the library is read again when the app comes back, but only while the tab is the one shown, and at most
    /// once a minute. Coming back used to read it on every alert, sheet or Control Center, hidden or not. A return
    /// that found the tab hidden is remembered: the library is read when the tab is next shown.
    @MainActor
    final class ComingBack {
        private(set) var owed = false
        private let throttle: LookThrottle

        init(now: @escaping () -> Date = { Date() }) {
            throttle = LookThrottle(now: now)
        }

        func cameBack() {
            owed = true
        }

        /// True when the library should be read now; the read counts as begun.
        func due(shown: Bool, active: Bool, for model: PodcastsModel) -> Bool {
            guard owed, shown, active, throttle.begin(for: model) else { return false }
            owed = false
            return true
        }

        /// The read brought nothing to keep: it is still owed, and due at the next show or return.
        func failed() {
            owed = true
            throttle.forget()
        }
    }

    private func lookIfDue(_ model: PodcastsModel, shown: Bool, active: Bool) {
        guard looks.due(shown: shown, active: active, for: model) else { return }
        Task {
            await model.retry()
            if !Self.settled(model) {
                looks.failed()
            }
        }
    }

    /// The library the server gave (or its "nothing yet") is on the page; anything else is still owed a read.
    static func settled(_ model: PodcastsModel) -> Bool {
        switch model.viewState {
        case .content, .empty: !model.wentUnanswered
        case .loading, .offline, .failed: false
        }
    }

    var body: some View {
        if let model = models.model(for: platform.person?.podcastsData) {
            PodcastsPage(model: model)
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    looks.cameBack()
                    lookIfDue(model, shown: shellTab.isShown, active: true)
                }
                .onChange(of: shellTab.isShown) { _, shown in
                    lookIfDue(model, shown: shown, active: scenePhase == .active)
                }
                // midnight with the tab open: today's brief becomes yesterday's at once (F104)
                .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
                    model.rewordForToday()
                }
        } else {
            RColor.backgroundCanvas.ignoresSafeArea()
        }
    }
}
