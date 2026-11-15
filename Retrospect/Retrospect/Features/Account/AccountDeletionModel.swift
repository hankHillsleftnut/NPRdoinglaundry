//
//  AccountDeletionModel.swift
//  ST.live.delete: "delete account…" on the account page. The model asks, sends the deletion once, and says
//  goodbye only when the account is gone (`.deleted`); every refusal keeps the dialog open with a line saying why,
//  and the phone untouched. The ports are plain closures so tests fake Apple, the platform and the clock; the live
//  ports are built in `LiveAccountPage.swift` (`make(platform:)`), the one file that names the platform's deletion.
//  The model logs nothing: no code, no token, no line.
//
import Foundation
import Observation

@MainActor @Observable
final class AccountDeletionModel {
    enum Problem: Equatable {
        case offline, differentAppleAccount, appleRefused, noAnswer, notNow

        init(_ problem: Session.DeletionProblem) {
            switch problem {
            case .differentAppleAccount: self = .differentAppleAccount
            case .appleRefused: self = .appleRefused
            case .noAnswer: self = .noAnswer
            case .notNow: self = .notNow
            }
        }

        /// Provisional words (A-2: the founder approves the wording from a still).
        var line: String {
            switch self {
            case .offline: "needs a connection. try again when you're online."
            case .differentAppleAccount: "that's a different apple account. use the one you signed in with."
            case .appleRefused: "apple didn't confirm it. try again."
            case .noAnswer: "retro didn't answer. check your connection and try again."
            case .notNow: "retro couldn't delete it just now. nothing was lost. try again."
            }
        }
    }

    enum State: Equatable {
        case idle
        case asking
        case deleting
        case goodbye
        case problem(Problem)
    }

    struct Ports {
        var delete: (any Session.AppleReauthorizing) async -> Session.DeletionOutcome
        var finish: () async -> Void
        var apple: () -> any Session.AppleReauthorizing
        var sleep: (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    }

    /// How long the goodbye stays before the session ends.
    static let dwell = Duration.milliseconds(1500)

    private(set) var state: State = .idle
    @ObservationIgnored private let ports: Ports
    @ObservationIgnored private var running: Task<Void, Never>?

    init(ports: Ports) {
        self.ports = ports
    }

    /// The dialog is showing (asking, working, or saying why not).
    var showsDialog: Bool {
        switch state {
        case .asking, .deleting, .problem: true
        case .idle, .goodbye: false
        }
    }

    func ask() {
        if state == .idle {
            state = .asking
        }
    }

    /// Closes the dialog and clears a problem. A deletion on its way, or the goodbye, can't be cancelled.
    func cancel() {
        switch state {
        case .asking, .problem: state = .idle
        case .idle, .deleting, .goodbye: break
        }
    }

    /// "delete account": a second tap while it runs does nothing.
    func confirm() {
        switch state {
        case .deleting, .goodbye: return
        case .idle, .asking, .problem: break
        }
        state = .deleting
        running = Task { await run() }
    }

    /// Waits for the current run (the deletion, and after `.deleted` the goodbye and the session's end).
    func finished() async {
        await running?.value
    }

    private func run() async {
        let outcome = await ports.delete(ports.apple())
        switch outcome {
        case .deleted:
            state = .goodbye
            await ports.sleep(Self.dwell)
            await ports.finish()
        case .cancelledAtApple:
            state = .idle
        case .sessionEnded:
            // the session ended the normal way: the root goes back to sign-in, the dialog closes
            state = .idle
        case .offline:
            state = .problem(.offline)
        case let .failed(problem):
            state = .problem(Problem(problem))
        }
    }
}

extension AccountDeletionModel {
    /// The launcher's and the sample settings' model: nothing is sent anywhere, the goodbye never ends the session.
    static func sample(outcome: Session.DeletionOutcome = .deleted) -> AccountDeletionModel {
        AccountDeletionModel(ports: .init(
            delete: { _ in outcome }, finish: {}, apple: { NoAppleReauthorizer() }, sleep: { _ in }
        ))
    }
}

@MainActor
private final class NoAppleReauthorizer: Session.AppleReauthorizing {
    func freshCode() async throws -> Session.AppleCode {
        Session.AppleCode(code: "sample", user: "sample")
    }
}
