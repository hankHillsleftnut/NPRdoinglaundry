//
//  PrivacyModel.swift
//  PV.privacy, ON-5 (Paper p-J-0 16FA-0): the privacy page's decisions, apart from the view so they
//  can be tested. Founder, 5 Nov (F53): the page no longer moves on by itself. It has a privacy
//  policy link (the paywall's own destination, `LegalLinks`) and one way on; a tap elsewhere, the end of
//  Retro's reading or the composer's corner never moves it (this replaces the 23 Oct "no continue button,
//  moves on when the reading ends"). App Review 5.1.2(i) (29 Dec): the way on is an agreement, "i agree",
//  to the named companies being sent what is listed; "not now" stays on the page and says why Retro
//  can't go on without it. The list has a version (`consentVersion`), and the host keeps the version
//  agreed to, with its date, on the phone. The host hears `onAdvance` or `onBack`, once, never both.
//  Once "not now" was pressed the page also offers the two ways out settings has, sign out and delete account
//  (App Review 5.1.1(v): deletion must be reachable by someone who never agrees); they are settings' own flows,
//  handed in as `PrivacyWayOut`, and the model only stops the reading when one opens.
//  Nothing here logs.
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
    /// ON-5's place in the flow (App Review 5.1.2(i), 29 Dec: before the first question): the bar is empty, as it is
    /// on the first question (F322: nothing is filled before the first answer), so it never steps back when the
    /// questions open. The first checkpoint's circle (F326) now fills as connect arrives (`ConnectModel.progress`).
    static let progress = FlowProgress(from: QuestionsModel.firstProgress.lowerBound, to: QuestionsModel.firstProgress.lowerBound)
    /// The privacy policy: the one destination the paywall's "privacy" link opens (`LegalLinks`, the plist's
    /// `PrivacyPolicyURL`). nil (the plist has none) hides the link rather than send it anywhere else.
    static var policyURL: URL? {
        LegalLinks.main.privacy
    }

    /// Where the page is in its one life. `left` is terminal: a host that shows ON-5 again builds a
    /// fresh model (FR.root), or back and "i agree" do nothing.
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
    /// "not now" was pressed: the page stays and says why Retro can't go on without the agreement.
    private(set) var hasDeclined = false

    /// The page has been left, one way or the other: nothing else fires.
    var hasLeft: Bool {
        phase == .left
    }

    @ObservationIgnored private let readAloud: any PrivacyReadAloud
    @ObservationIgnored private let policyURL: URL?
    @ObservationIgnored private let onAdvance: () -> Void
    @ObservationIgnored private let onBack: (() -> Void)?

    init(
        readAloud: any PrivacyReadAloud,
        policyURL: URL? = LegalLinks.main.privacy,
        onAdvance: @escaping () -> Void,
        onBack: (() -> Void)? = nil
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
    /// `agree()` does. A run cancelled with the page ends quietly.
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

    /// "i agree" (and VoiceOver's action of the same name): the only way forward. The host keeps the agreement.
    func agree() {
        guard phase != .left else { return }
        phase = .left
        readAloud.stop()
        onAdvance()
    }

    /// "not now": nothing moves. The page says why Retro can't go on, and "i agree" stays for whenever they are ready.
    func notNow() {
        guard phase != .left else { return }
        hasDeclined = true
    }

    /// "sign out" or "delete account" was pressed under the "not now" line: Retro stops reading, so no voice runs under
    /// the sheet or the dialog. Nothing moves, and "i agree" still works when they come back.
    func wayOutOpened() {
        guard phase != .left else { return }
        readAloud.stop()
    }

    /// Whether the page has a way back. In the first run it has none: it is the run's first page (29 Dec).
    var hasBack: Bool {
        onBack != nil
    }

    /// The back chevron, where a host gives the page a way back.
    func back() {
        guard phase != .left, let onBack else { return }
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
    /// 29 Dec: "these companies help me understand it" became "i send it to these companies": what is agreed to, said plainly.
    static let body = "i only read what you connect and tell me. to understand it, i send it to these companies, "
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
    /// transcripts (Supadata: the links of YouTube videos the person saves or sends). A new provider in either service goes here first,
    /// with a new `consentVersion`.
    static let providers: [Provider] = [
        Provider(name: "openai and anthropic", sees: "what you write, say and connect, health too if you connect it"),
        Provider(name: "elevenlabs", sees: "what i say back to you, to speak it"),
        Provider(name: "perplexity", sees: "questions drawn from what you tell me, and the public handles you give me"),
        Provider(name: "supadata", sees: "links to youtube videos you save, to read what is said in them"),
    ]
    /// The version of `providers` a person agrees to. Any change to the list (a company, or what one is sent) takes
    /// the next number, so the agreement kept on the phone no longer matches and the first run asks again. A test
    /// holds every version's list word for word and fails when the list changes without a new number.
    static let consentVersion = 1
    static let policyLink = "read the privacy policy"
    static let agreeTitle = "i agree"
    static let notNowTitle = "not now"
    /// Under "i agree" once "not now" was pressed, in the place "not now" held.
    static let notNowLine = "retro can't work without these companies. agree whenever you're ready."
    /// Read when the page arrives: where you are, then the title.
    static let arrival = "privacy. \(title)"
}
