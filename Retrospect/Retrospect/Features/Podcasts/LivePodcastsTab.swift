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
    @State private var models = Models()

    var body: some View {
        if let model = models.model(for: platform.person?.podcastsData) {
            PodcastsPage(model: model)
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active else { return }
                    Task { await model.retry() }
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
