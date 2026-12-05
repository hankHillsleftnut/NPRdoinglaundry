//
//  PrivacyModel.swift
//  PV.privacy, ON-5 (Paper p-J-0 16FA-0): the privacy page's decisions, apart from the view so they
//  can be tested. Founder, 5 Nov (F53): the page no longer moves on by itself. It has a privacy
//  policy link (the paywall's own destination, `LegalLinks`) and a next button; only next moves on,
//  so a tap elsewhere, the end of Retro's reading or the composer's corner never does (this replaces
//  the 23 Oct "no continue button, moves on when the reading ends"). The host hears `onAdvance` or
//  `onBack`, once, never both. Nothing here logs.
//
import Foundation
import Observation

/// Where the one flow progress line stands as a page opens: `from` is where the last page left
/// it, `to` is this page's place. Both 0…1; the line travels from one to the other on arrival.
struct FlowProgress: Equatable {
    let from: Double
    let to: Double

    init(from: Double, to: Double) {
        self.from = Self.clamped(from)
        self.to = Self.clamped(to)
    }

    private static func clamped(_ value: Double) -> Double {
        min(max(value, 0), 1)
    }
}

/// Retro reading the page aloud. `read()` returns true when it reached the end, false when it was
/// stopped or cancelled first. `stop()` cuts it off.
@MainActor
protocol PrivacyReadAloud: AnyObject, Sendable {
    func read() async -> Bool
    func stop()
}

@MainActor @Observable
final class PrivacyModel {
    /// ON-5's place in the flow (change 44: after the fourth question): the first checkpoint, arriving from the first
    /// questions' 26%. F326 (founder, 16 Nov: "the black UI needs to fill that blob"): exactly the checkpoint, so the
    /// ink lands on its circle and fills it (0.33 stopped a point short of it).
    static let progress = FlowProgress(from: QuestionsModel.firstProgress.upperBound, to: Double(RCheckpointBar.flowStops[0]))
    /// The privacy policy: the one destination the paywall's "privacy" link opens (`LegalLinks`, the plist's
    /// `PrivacyPolicyURL`). nil (the plist has none) hides the link rather than send it anywhere else.
    static var policyURL: URL? {
        LegalLinks.main.privacy
    }

    /// Where the page is in its one life. `left` is terminal: a host that shows ON-5 again builds a
    /// fresh model (FR.root), or back and next do nothing.
    enum Phase: Equatable {
        /// On screen, Retro reading.
        case reading
        /// The page went off screen while Retro was reading; it reads again when it returns.
        case offScreen
        /// Moved on or backed out: nothing else fires.
        case left
    }

    private(set) var phase: Phase = .reading
    /// The privacy policy sheet is open.
    private(set) var isPolicyOpen = false

    /// The page has been left, one way or the other: nothing else fires.
    var hasLeft: Bool {
        phase == .left
    }

    @ObservationIgnored private let readAloud: any PrivacyReadAloud
    @ObservationIgnored private let policyURL: URL?
    @ObservationIgnored private let onAdvance: () -> Void
    @ObservationIgnored private let onBack: () -> Void

    init(
        readAloud: any PrivacyReadAloud,
        policyURL: URL? = LegalLinks.main.privacy,
        onAdvance: @escaping () -> Void,
        onBack: @escaping () -> Void
    ) {
        self.readAloud = readAloud
        self.policyURL = policyURL
        self.onAdvance = onAdvance
        self.onBack = onBack
    }

    /// Whether the policy link is drawn: only when there is a destination.
    var hasPolicy: Bool {
        policyURL != nil
    }

    /// The destination the policy sheet shows.
    var policy: URL? {
        policyURL
    }

    // MARK: Page events

    /// The page is on screen: Retro reads it (`.task`). However the reading ends, nothing moves: only
    /// `next()` does. A run cancelled with the page ends quietly.
    func run() async {
        switch phase {
        case .reading:
            break
        case .offScreen:
            phase = .reading
        case .left:
            return
        }
        _ = await readAloud.read()
    }

    /// The page went off screen: no voice without the page. It reads again if the page returns.
    func pageLeft() {
        if phase == .reading {
            phase = .offScreen
        }
        readAloud.stop()
    }

    /// The next button (and VoiceOver's "move on" action, the magic tap): the only way forward.
    func next() {
        guard phase != .left else { return }
        phase = .left
        readAloud.stop()
        onAdvance()
    }

    /// The back chevron: the host returns to the last question.
    func back() {
        guard phase != .left else { return }
        phase = .left
        readAloud.stop()
        onBack()
    }

    /// "read the privacy policy".
    func openPolicy() {
        guard phase != .left, policyURL != nil else { return }
        isPolicyOpen = true
    }

    /// The policy sheet closed (done, or swiped away).
    func policyClosed() {
        isPolicyOpen = false
    }

    // MARK: Words (Paper ON-5, verbatim; lowercase is the design system's)

    static let title = "what you tell me stays yours."
    /// Audit H5 (F626, 3 Dec; App Review 5.1.2(i)): "a few trusted companies" became the named ones, listed under it.
    static let body = "i only read what you connect and tell me. these companies help me understand it, "
        + "and more of it moves onto your phone over time. i never sell it. delete everything, anytime."

    /// One outside company and what it is sent.
    struct Provider: Equatable, Identifiable {
        let name: String
        let sees: String

        var id: String {
            name
        }

        /// "openai and anthropic · what you write, say and connect, …"
        var line: String {
            "\(name) · \(sees)"
        }
    }

    /// Audit H5: every outside AI company that is sent a person's data, and what it is sent, as the server and the
    /// brain do it (read 3 Dec): the models that read and write (OpenAI: reading, facts, search embeddings; Anthropic:
    /// episodes, replies, threads), Retro's voice (ElevenLabs: the words Retro says), web research (Perplexity: research
    /// questions the model writes from the person's material, and the social handles a person gives), and video
    /// transcripts (Supadata: the links of YouTube videos the person saves or sends). A new provider in either service goes here first.
    static let providers: [Provider] = [
        Provider(name: "openai and anthropic", sees: "what you write, say and connect, health too if you connect it"),
        Provider(name: "elevenlabs", sees: "what i say back to you, to speak it"),
        Provider(name: "perplexity", sees: "questions drawn from what you tell me, and the public handles you give me"),
        Provider(name: "supadata", sees: "links to youtube videos you save, to read what is said in them"),
    ]
    static let policyLink = "read the privacy policy"
    /// App Review 5.1.2(i) (5 Dec, before external TestFlight): moving on is the person's explicit yes to the
    /// companies listed above, so the one button says so.
    static let nextTitle = "i agree"
    /// Read when the page arrives: where you are, then the title.
    static let arrival = "privacy. \(title)"
    /// The VoiceOver action that moves on.
    static let moveOnAction = "move on"
}
