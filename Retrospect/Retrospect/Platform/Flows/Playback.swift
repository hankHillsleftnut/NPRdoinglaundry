//
//  Playback.swift
//  The player's seam (ui-engineer.md §4, the playback row): what the brief player (JR-2),
//  the mini-player and later the episode player read. Views build against SamplePlayback
//  (UI3.0); the Platform engineer builds the live player (PLP.1a) behind the same protocol.
//
import Foundation
import Observation

extension Flows {
    /// Something that can be played: today's brief now, episodes later (contract 03).
    struct PlaybackItem: Identifiable, Hashable, Sendable {
        enum Kind: Hashable, Sendable {
            case brief
            case episode
        }

        /// A stretch of the audio with its words: a brief's part, or an episode's chapter.
        struct Part: Identifiable, Hashable, Sendable {
            /// The part's position, from 0.
            let id: Int
            /// Episodes' chapters have titles; brief parts don't.
            let title: String?
            let text: String
            let startSeconds: Double

            /// Words shown on screen come without performance tags (F62).
            init(id: Int, title: String?, text: String, startSeconds: Double) {
                self.id = id
                self.title = title?.withoutPerformanceTags
                self.text = text.withoutPerformanceTags
                self.startSeconds = startSeconds
            }
        }

        let id: String
        let kind: Kind
        let title: String
        let parts: [Part]
        /// From the contract; the player's own `duration` replaces it once audio has loaded.
        let durationSeconds: Double?
        /// An episode's signed audio link, handed over with the episode that was just fetched (P.load-audio), so
        /// the player downloads from it instead of asking for the episode a second time. Nil for a brief, and for
        /// an item made without its episode (a failed open): the player then asks for the link itself.
        /// Never logged or shown: it is a private address.
        let audio: Backend.Podcasts.Audio?

        /// The title is shown (header, share, lock screen): no performance tags (F62).
        init(id: String, kind: Kind, title: String, parts: [Part], durationSeconds: Double?, audio: Backend.Podcasts.Audio? = nil) {
            self.id = id
            self.kind = kind
            self.title = title.withoutPerformanceTags
            self.parts = parts
            self.durationSeconds = durationSeconds
            self.audio = audio
        }
    }

    enum PlaybackState: Hashable, Sendable {
        /// Nothing loaded.
        case idle
        case buffering
        case playing
        case paused
        case ended
        case failed(Failure)
        /// Offline, and this audio isn't on the phone.
        case offline
    }

    /// The one player in the app. Only one item plays at a time; loading another replaces it.
    @MainActor
    protocol Playback: AnyObject, Observable {
        var item: PlaybackItem? { get }
        var state: PlaybackState { get }
        /// Seconds from the start.
        var position: Double { get }
        /// Nil until the audio's length is known.
        var duration: Double? { get }
        /// How much is downloaded, 0…1, for episodes; nil for briefs (they're short enough not to show it).
        var buffered: Double? { get }
        /// The part playing now, as an index into `item.parts`.
        var currentPart: Int? { get }
        /// Playback speed, 1 for normal; the player's speed control sets it.
        var rate: Double { get set }

        /// Loads an item, paused at the start (or where the person left it).
        func load(_ item: PlaybackItem) async
        func play()
        func pause()
        /// Clamped to the audio; seeking past the end ends playback.
        func seek(to seconds: Double)
        /// Forward or back by `seconds`, clamped to the audio.
        func skip(by seconds: Double)
    }
}
