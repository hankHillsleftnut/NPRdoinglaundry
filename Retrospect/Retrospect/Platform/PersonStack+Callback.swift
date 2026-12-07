import Foundation

extension Platform.PersonStack {
    /// Getting ready's "call me back": lives with the person, not the page, so it still watches after the person
    /// has left the first run. A launch with a call back asked for and not yet sent watches again. Stopped with the
    /// stack, so one person's story never notifies for the next.
    @MainActor
    final class Callback: Group {
        let story: LiveStoryCallback

        private init(story: LiveStoryCallback) {
            self.story = story
        }

        static func open(episode: LiveFirstEpisode, flags: Store.PersonFlags) -> Callback {
            let story = LiveStoryCallback(episode: episode, marks: flags, notifier: SystemNotifier(), soon: LiveStoryCallback.soonRequested)
            Task { await story.resume() }
            return Callback(story: story)
        }

        func close() async {
            story.stop()
        }
    }

    /// Getting ready's call back; read it as `platform.person?.storyCallback`.
    var storyCallback: LiveStoryCallback {
        group(Callback.self).story
    }
}
