import Foundation

extension Platform.PersonStack {
    /// PC.live.data: the podcast library's live data for this person. Built from the stack's own client, stopped
    /// with the stack (before the outbox and the player), so one person's library never shows for the next.
    @MainActor
    final class Podcasts: Group {
        let data: LivePodcastsData
        /// FR.b4.ready: the first run's "is my episode there yet?", read from the same data.
        let firstEpisode: LiveFirstEpisode

        private init(data: LivePodcastsData) {
            self.data = data
            firstEpisode = LiveFirstEpisode(podcasts: data)
        }

        static func open(client: any Backend.Sending) -> Podcasts {
            Podcasts(data: LivePodcastsData(repository: Platform.Repositories.Podcasts(client: client)))
        }

        /// Erases the shown library, drops what the repository kept and refuses any answer still on its way.
        func close() async {
            firstEpisode.stop()
            await data.stop()
        }
    }

    /// The person's podcast library data; read it as `platform.person?.podcastsData`.
    var podcastsData: LivePodcastsData {
        group(Podcasts.self).data
    }

    /// The first run's episode seam; frozen when the stack closes.
    var firstEpisode: LiveFirstEpisode {
        group(Podcasts.self).firstEpisode
    }
}
