import Foundation
import MediaPlayer
@testable import Retrospect
import Testing

/// The system's lock screen, recorded: what `LivePlayback` told it, and a way to press its controls.
@MainActor
final class FakeNowPlaying: Platform.Media.NowPlayingSink {
    let commands: AsyncStream<Platform.Media.RemoteCommand>
    private let feed: AsyncStream<Platform.Media.RemoteCommand>.Continuation
    private(set) var updates: [Platform.Media.NowPlayingInfo?] = []

    init() {
        (commands, feed) = AsyncStream.makeStream(of: Platform.Media.RemoteCommand.self, bufferingPolicy: .unbounded)
    }

    func update(_ info: Platform.Media.NowPlayingInfo?) {
        updates.append(info)
    }

    func press(_ command: Platform.Media.RemoteCommand) {
        feed.yield(command)
    }
}

/// PC.nowplaying: the words the lock screen shows, without MediaPlayer.
struct NowPlayingInfoTests {
    private typealias Info = Platform.Media.NowPlayingInfo

    private static let episode = Flows.PlaybackItem(
        id: "e1", kind: .episode, title: "the week you started",
        parts: [
            .init(id: 0, title: "the setup", text: "", startSeconds: 0),
            .init(id: 1, title: "the standup", text: "", startSeconds: 120),
            .init(id: 2, title: "the turn", text: "", startSeconds: 300),
            .init(id: 3, title: "the close", text: "", startSeconds: 500),
        ],
        durationSeconds: 600
    )

    private static let brief = Flows.PlaybackItem(
        id: "b1", kind: .brief, title: "today's brief",
        parts: [.init(id: 0, title: nil, text: "one", startSeconds: 0), .init(id: 1, title: nil, text: "two", startSeconds: 30)],
        durationSeconds: 60
    )

    @Test("an episode in its second chapter: title, 'chapter 2 of 4 · the standup', position, duration, rate 1 while playing")
    func episodePlaying() {
        let info = Info.make(item: Self.episode, state: .playing, position: 252, duration: 600, currentPart: 1, rate: 1.5)
        #expect(info == Info(title: "the week you started", subtitle: "chapter 2 of 4 · the standup", duration: 600, position: 252, rate: 1.5))
        #expect(info?.artist == "retrospect")
    }

    @Test("paused, buffering: rate 0 and the same words")
    func notPlaying() {
        for state in [Flows.PlaybackState.paused, .buffering] {
            let info = Info.make(item: Self.episode, state: state, position: 10, duration: 600, currentPart: 0, rate: 1)
            #expect(info?.rate == 0)
            #expect(info?.position == 10)
            #expect(info?.subtitle == "chapter 1 of 4 · the setup")
        }
    }

    @Test("a brief shows its title and 'retrospect'; untitled parts give no subtitle")
    func brief() {
        let info = Info.make(item: Self.brief, state: .playing, position: 5, duration: 60, currentPart: 0, rate: 1)
        #expect(info?.title == "today's brief")
        #expect(info?.artist == "retrospect")
        #expect(info?.subtitle == nil)
    }

    @Test("an item without parts has no subtitle")
    func noParts() {
        let bare = Flows.PlaybackItem(id: "e2", kind: .episode, title: "bare", parts: [], durationSeconds: nil)
        let info = Info.make(item: bare, state: .paused, position: 0, duration: nil, currentPart: nil, rate: 1)
        #expect(info?.subtitle == nil)
        #expect(info?.duration == nil)
    }

    @Test("ended: rate 0 at the duration")
    func ended() {
        let info = Info.make(item: Self.episode, state: .ended, position: 590, duration: 600, currentPart: 3, rate: 1)
        #expect(info?.rate == 0)
        #expect(info?.position == 600)
    }

    @Test("nothing loaded, idle, failed or offline: nothing to show")
    func nothing() {
        #expect(Info.make(item: nil, state: .paused, position: 0, duration: nil, currentPart: nil, rate: 1) == nil)
        for state in [Flows.PlaybackState.idle, .failed(Flows.Failure(.network)), .offline] {
            #expect(Info.make(item: Self.episode, state: state, position: 0, duration: 600, currentPart: 0, rate: 1) == nil)
        }
    }
}

/// The system centre is shared across person stacks, including stacks retained while signing out.
@MainActor
@Suite(.serialized)
struct SystemNowPlayingOwnershipTests {
    @Test("an idle stack and an old stack's unload or deinit cannot disable the current stack's controls")
    func onlyTheOwnerChangesTheCenter() {
        var old: Platform.Media.SystemNowPlaying? = Platform.Media.SystemNowPlaying()
        let info = Platform.Media.NowPlayingInfo(title: "episode", position: 0, rate: 1)
        old?.update(info)
        let current = Platform.Media.SystemNowPlaying()
        let center = MPRemoteCommandCenter.shared()
        #expect(center.playCommand.isEnabled)
        current.update(info)
        old?.update(nil)
        old = nil
        #expect(center.playCommand.isEnabled)
        #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String == "episode")
        current.update(nil)
        #expect(!center.playCommand.isEnabled)
        #expect(MPNowPlayingInfoCenter.default().nowPlayingInfo == nil)
    }
}
