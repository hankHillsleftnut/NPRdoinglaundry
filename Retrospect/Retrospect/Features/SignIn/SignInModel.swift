//
//  SignInModel.swift
//  PI0: the sign-in page's state. Two looks of one page: the splash for a phone that has never signed
//  in, and "welcome back" for one that has (docs/design/ios-build-notes.md, AC-1 trigger). It owns
//  what is true (signing in, failed, offline) and nothing else; every door is behind
//  `SignInCoordinating`. A dismissed sheet changes nothing; a failure keeps the button and says so.
//
import AuthenticationServices
import Foundation
import Observation

@MainActor @Observable
final class SignInModel {
    /// The splash (first time on this phone) or welcome back (signed in here before).
    enum Look: Equatable {
        case splash, returning
    }

    enum Phase: Equatable {
        case rest
        /// Apple said yes and the server is answering; on welcome back this is "restoring".
        case signingIn
        case failed
    }

    /// The page keeps its look: no control on it changes one into the other (F529 took "new here?" away). Only the
    /// sample demo's model still turns welcome back into the splash (`startFresh`).
    private(set) var look: Look
    private(set) var phase: Phase
    private(set) var isOnline: Bool
    /// Counts of failures and successes, for the haptics (each fires once per change).
    private(set) var failures = 0
    private(set) var arrivals = 0

    /// Where the page hands on: the stage follows the access state (PL1.9). Contract: the root replaces this
    /// page when this fires. The phase deliberately stays `.signingIn` (the wait holds through the swap and a
    /// second hand-off is ignored); a root that keeps the page mounted must make a new model.
    var onSignedIn: (_ firstName: String?, _ access: Session.AccessState) -> Void = { _, _ in }

    /// Set when this page was opened through one of the invite gate's doors (change 39): the way back to the gate,
    /// where a person with a code starts. The page then shows "have an invite code?" (`offersBackToCode`).
    @ObservationIgnored var onBackToGate: (() -> Void)?

    @ObservationIgnored private let coordinator: any SignInCoordinating

    init(look: Look, coordinator: any SignInCoordinating, phase: Phase = .rest, isOnline: Bool = true) {
        self.look = look
        self.coordinator = coordinator
        self.phase = phase
        self.isOnline = isOnline
    }

    func prepare(_ request: ASAuthorizationAppleIDRequest) {
        coordinator.prepare(request)
    }

    var offersGoogle: Bool {
        coordinator.offersGoogle
    }

    func googleStarted() async {
        guard offersGoogle, buttons == .rest else { return }
        phase = .signingIn
        await apply(coordinator.google())
    }

    /// Apple's sheet closed. Only a usable credential starts the sign-in; a dismissed sheet is silent.
    func appleFinished(_ result: Result<ASAuthorization, any Error>) async {
        guard phase != .signingIn else { return }
        phase = .signingIn
        await apply(coordinator.complete(result))
    }

    private func apply(_ result: SignInResult) {
        switch result {
        case .cancelled:
            phase = .rest
        case .failed:
            phase = .failed
            failures += 1
        case let .signedIn(name, access):
            arrivals += 1
            onSignedIn(name, access)
        }
    }

    /// Welcome back becomes the splash, the first-run start. No control on the page calls this since F529 (the
    /// "new here? get started" link is gone); the sample demo's model still does, to start a fresh first run
    /// (`DemoModel`, edge T16). From rest or a failure only: while Apple's answer is being checked the page holds
    /// still. The failure goes with the look (it belonged to the welcome-back try); the connection stays.
    func startFresh() {
        guard look == .returning, phase != .signingIn else { return }
        look = .splash
        phase = .rest
    }

    /// f191, change 39: a page reached through one of the gate's doors ("join the waitlist", "already a member?
    /// sign in") keeps a way back to the code boxes, on both looks. Without it a person who took the wrong door
    /// could only sign in or quit the app (the door is remembered for the whole launch).
    var offersBackToCode: Bool {
        onBackToGate != nil
    }

    /// Back to the gate. Never while Apple's answer is being checked: the page holds still then.
    func backToCode() {
        guard offersBackToCode, phase != .signingIn else { return }
        onBackToGate?()
    }

    /// Follows the phone's connection: offline, the button rests disabled with the reason.
    func watch(_ changes: AsyncStream<Bool>) async {
        for await online in changes {
            isOnline = online
        }
    }

    func setOnline(_ online: Bool) {
        isOnline = online
    }

    // MARK: Words

    var title: String {
        look == .splash ? Self.splashTitle : "welcome back."
    }

    /// The line under the title. It becomes the wait while signing in.
    var line: String {
        phase == .signingIn ? waitLine : restLine
    }

    /// The line at rest and the wait that replaces it. The page lays out room for the taller of
    /// the two, so the title never moves when one becomes the other.
    var restLine: String {
        look == .splash ? Self.splashLine : "sign in to pick up where you left off."
    }

    var waitLine: String {
        look == .splash ? "signing you in…" : "bringing back your entries and episodes…"
    }

    /// The one line above the button after a failure (the same words on both looks: AC-1's
    /// approved board in Paper and the handoff say "nothing is lost").
    var failure: String? {
        phase == .failed ? Self.failureLine : nil
    }

    static let failureLine = "that didn't work. nothing is lost; try again."

    var buttons: RSignInButtons.State {
        if phase == .signingIn {
            return .pending
        }
        return isOnline ? .rest : .disabled(reason: Self.offlineReason)
    }

    static let offlineReason = "connect to sign in"

    /// The splash's promise and line are "an experiment" (the founder's tag): one place to change them.
    static let splashTitle = "everything about you, finally connected."
    static let splashLine = "retrospect gets to know you, and tells you what it sees."
    static let legal = "by continuing you agree to the terms · privacy"

    /// Audit H2: the legal line with "terms" and "privacy" linked to their pages when the site is set; plain words
    /// otherwise (no dead links).
    static func legalLine(_ links: LegalLinks) -> AttributedString {
        var line = AttributedString(legal)
        for (word, url) in [("terms", links.terms), ("privacy", links.privacy)] {
            if let url, let range = line.range(of: word) {
                line[range].link = url
                line[range].underlineStyle = .single
            }
        }
        return line
    }

    /// f191: the way back to the gate from a page a signed-out person reached through one of its doors.
    static let backToCode = "have an invite code?"
}
