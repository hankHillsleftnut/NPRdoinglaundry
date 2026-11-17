import Foundation

extension Platform.PersonStack {
    /// PC.live.data: the podcast library's live data for this person. Built from the stack's own client, stopped
    /// with the stack (before the outbox and the player), so one person's library never shows for the next.
    @MainActor
    final class Podcasts: Group {
        let data: LivePodcastsData
        /// FR.b4.ready: the first run's "is my episode there yet?", read from the same data.
        let firstEpisode: LiveFirstEpisode
        /// Change 48: getting ready's thinking-aloud lines, from the first read of calendar and mail.
        let dreaming: LiveDreaming

        private init(data: LivePodcastsData, dreaming: LiveDreaming) {
            self.data = data
            firstEpisode = LiveFirstEpisode(podcasts: data)
            self.dreaming = dreaming
        }

        static func open(client: any Backend.Sending) -> Podcasts {
            Podcasts(data: LivePodcastsData(repository: Platform.Repositories.Podcasts(client: client)), dreaming: LiveDreaming(client: client))
        }

        /// Erases the shown library, drops what the repository kept and refuses any answer still on its way.
        func close() async {
            firstEpisode.stop()
            dreaming.stop()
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

    /// Getting ready's thinking-aloud lines (change 48); frozen when the stack closes.
    var dreaming: LiveDreaming {
        group(Podcasts.self).dreaming
    }
}
