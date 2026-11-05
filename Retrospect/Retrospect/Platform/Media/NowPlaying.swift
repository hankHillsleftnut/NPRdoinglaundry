//
//  NowPlaying.swift
//  PC.nowplaying · the lock screen and Control Center show and control what the one player holds. The seam is a
//  protocol so the system is a fake in tests: `NowPlayingInfo` is the words (pure), `NowPlayingSink` takes them and
//  hands back the system's remote commands, `SystemNowPlaying` is the real one (MediaPlayer). No artwork yet.
//  The person's title goes to the system and nowhere else: nothing here logs.
//
import Foundation
import MediaPlayer

extension Platform.Media {
    /// What the system shows for the item playing now.
    struct NowPlayingInfo: Equatable, Sendable {
        var title: String
        var artist = "retrospect"
        /// "chapter 2 of 4 · the standup"; nil without titled parts.
        var subtitle: String?
        var duration: Double?
        var position: Double
        /// 0 when not playing; the real rate when playing (the system interpolates the elapsed time from it).
        var rate: Double

        // Nil when nothing is loaded or the item can't play (the lock screen clears).
        // swiftlint:disable:next function_parameter_count
        static func make(
            item: Flows.PlaybackItem?, state: Flows.PlaybackState, position: Double, duration: Double?, currentPart: Int?, rate: Double
        ) -> NowPlayingInfo? {
            guard let item else { return nil }
            let playing: Bool
            switch state {
            case .idle, .failed, .offline: return nil
            case .playing: playing = true
            case .buffering, .paused, .ended: playing = false
            }
            var shown = max(position, 0)
            if state == .ended, let duration {
                shown = duration
            } else if let duration {
                shown = min(shown, duration)
            }
            return NowPlayingInfo(
                title: item.title, subtitle: subtitle(for: item, currentPart: currentPart), duration: duration, position: shown,
                rate: playing ? rate : 0
            )
        }

        /// "chapter 1 of n · <title>" for a titled part of a parted item.
        static func subtitle(for item: Flows.PlaybackItem, currentPart: Int?) -> String? {
            guard let currentPart, let index = item.parts.firstIndex(where: { $0.id == currentPart }),
                  let title = item.parts[index].title, !title.isEmpty
            else { return nil }
            return "chapter \(index + 1) of \(item.parts.count) · \(title)"
        }
    }

    /// A control pressed on the lock screen, Control Center or headphones.
    enum RemoteCommand: Equatable, Sendable {
        case play, pause, toggle, skipBack, skipForward
        case seek(Double)
    }

    /// Where the player tells the system what plays, and where the system's controls come back.
    @MainActor
    protocol NowPlayingSink: AnyObject {
        /// The item now playing; nil clears the lock screen and turns the controls off.
        func update(_ info: NowPlayingInfo?)
        var commands: AsyncStream<RemoteCommand> { get }
    }

    /// The real one: `MPNowPlayingInfoCenter` and `MPRemoteCommandCenter`. Back is 15 seconds, forward 30 (the transport's).
    @MainActor
    final class SystemNowPlaying: NowPlayingSink {
        static let skipBackSeconds = 15.0
        static let skipForwardSeconds = 30.0

        let commands: AsyncStream<RemoteCommand>
        private let feed: AsyncStream<RemoteCommand>.Continuation
        private var targets: [(MPRemoteCommand, Any)] = []
        private let id = UUID()
        private static var releaseControls: (() -> Void)?
        private static var ownerID: UUID?

        init() {
            (commands, feed) = AsyncStream.makeStream(of: RemoteCommand.self, bufferingPolicy: .unbounded)
        }

        /// Only the stack publishing an item owns targets in the process-wide command centre. Merely
        /// opening a stack must not disable the one still playing while the old store closes.
        private func claimControls() {
            guard Self.ownerID != id else { return }
            Self.releaseControls?()
            Self.releaseControls = { [weak self] in self?.removeTargets() }
            Self.ownerID = id
            let center = MPRemoteCommandCenter.shared()
            let feed = feed
            func add(_ command: MPRemoteCommand, _ send: @escaping @Sendable (MPRemoteCommandEvent) -> RemoteCommand?) {
                let token = command.addTarget { event in
                    guard let mapped = send(event) else { return .commandFailed }
                    feed.yield(mapped)
                    return .success
                }
                targets.append((command, token))
            }
            center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipBackSeconds)]
            center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipForwardSeconds)]
            add(center.playCommand) { _ in .play }
            add(center.pauseCommand) { _ in .pause }
            add(center.togglePlayPauseCommand) { _ in .toggle }
            add(center.skipBackwardCommand) { _ in .skipBack }
            add(center.skipForwardCommand) { _ in .skipForward }
            add(center.changePlaybackPositionCommand) { event in
                (event as? MPChangePlaybackPositionCommandEvent).map { .seek($0.positionTime) }
            }
        }

        isolated deinit {
            removeTargets()
            if Self.ownerID == id {
                Self.releaseControls = nil
                Self.ownerID = nil
                setEnabled(false)
                MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
            }
            feed.finish()
        }

        private func removeTargets() {
            for (command, token) in targets {
                command.removeTarget(token)
            }
            targets.removeAll()
        }

        func update(_ info: NowPlayingInfo?) {
            guard let info else {
                guard Self.ownerID == id else { return }
                removeTargets()
                Self.releaseControls = nil
                Self.ownerID = nil
                setEnabled(false)
                MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
                return
            }
            claimControls()
            setEnabled(true)
            var words: [String: Any] = [
                MPMediaItemPropertyTitle: info.title,
                MPMediaItemPropertyArtist: info.artist,
                MPNowPlayingInfoPropertyElapsedPlaybackTime: info.position,
                MPNowPlayingInfoPropertyPlaybackRate: info.rate,
            ]
            if let subtitle = info.subtitle {
                words[MPMediaItemPropertyAlbumTitle] = subtitle
            }
            if let duration = info.duration {
                words[MPMediaItemPropertyPlaybackDuration] = duration
            }
            MPNowPlayingInfoCenter.default().nowPlayingInfo = words
        }

        private func setEnabled(_ on: Bool) {
            let center = MPRemoteCommandCenter.shared()
            for command in [
                center.playCommand, center.pauseCommand, center.togglePlayPauseCommand, center.skipBackwardCommand,
                center.skipForwardCommand, center.changePlaybackPositionCommand,
            ] {
                command.isEnabled = on
            }
        }
    }
}
