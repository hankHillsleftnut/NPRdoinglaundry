//
//  AccountSignIn.swift
//  CN.google: the system sign-in sheet for an account source (Google today). The door hands back an address;
//  the sheet opens it and comes back when the server's callback redirects to `retrospect://integration-connected`.
//  Nothing from the address or the callback is ever logged.
//
import AuthenticationServices
import Foundation
import UIKit

/// How a sign-in sheet ended. `finished` carries the callback's two short names, already checked.
enum AccountSignInResult: Hashable, Sendable {
    case finished(provider: String, status: String)
    /// The person closed the sheet: not an error.
    case cancelled
    case failed
}

/// Opens an account's sign-in address and waits for the return.
@MainActor
protocol AccountSignIn: AnyObject {
    func run(url: URL) async -> AccountSignInResult
}

/// The system session's lifecycle, also exercised without presenting browser UI in tests.
@MainActor
protocol AccountSignInSession: AnyObject {
    func start() -> Bool
    func cancel()
}

extension ASWebAuthenticationSession: AccountSignInSession {}

/// The real sheet: `ASWebAuthenticationSession` on the `retrospect` scheme, not ephemeral so an account the
/// person is already signed in to is reused.
@MainActor
final class SystemAccountSignIn: NSObject, AccountSignIn, ASWebAuthenticationPresentationContextProviding {
    static let callbackScheme = "retrospect"
    typealias SessionFactory = @MainActor (URL, @escaping @Sendable (AccountSignInResult) -> Void) -> any AccountSignInSession
    private let makeSession: SessionFactory?
    private var session: (any AccountSignInSession)?
    private var pending: CheckedContinuation<AccountSignInResult, Never>?
    private var activeID: UUID?

    init(makeSession: SessionFactory? = nil) {
        self.makeSession = makeSession
        super.init()
    }

    func run(url: URL) async -> AccountSignInResult {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: .cancelled)
                    return
                }
                guard pending == nil else {
                    continuation.resume(returning: .failed)
                    return
                }
                pending = continuation
                activeID = id
                let completion: @Sendable (AccountSignInResult) -> Void = { [weak self] result in
                    Task { @MainActor in self?.complete(result, id: id) }
                }
                let session: any AccountSignInSession
                if let makeSession {
                    session = makeSession(url, completion)
                } else {
                    let browser = ASWebAuthenticationSession(url: url, callbackURLScheme: Self.callbackScheme) { callback, error in
                        completion(Self.result(callback: callback, error: error))
                    }
                    browser.prefersEphemeralWebBrowserSession = false
                    browser.presentationContextProvider = self
                    session = browser
                }
                self.session = session
                if !session.start() {
                    complete(.failed, id: id)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.complete(.cancelled, id: id, cancel: true) }
        }
    }

    private func complete(_ result: AccountSignInResult, id: UUID, cancel: Bool = false) {
        guard activeID == id, let pending else { return }
        let session = session
        self.pending = nil
        self.session = nil
        activeID = nil
        if cancel {
            session?.cancel()
        }
        pending.resume(returning: result)
    }

    nonisolated func presentationAnchor(for _: ASWebAuthenticationSession) -> ASPresentationAnchor {
        MainActor.assumeIsolated {
            let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            let windows = scenes.flatMap(\.windows)
            return windows.first(where: \.isKeyWindow) ?? windows.first ?? ASPresentationAnchor()
        }
    }

    /// The sheet's outcome as the app reads it: a closed sheet is `cancelled`; anything but a valid return is `failed`.
    nonisolated static func result(callback: URL?, error: (any Error)?) -> AccountSignInResult {
        if let error {
            let closed = (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin
            return closed ? .cancelled : .failed
        }
        guard let callback else { return .failed }
        return parse(callback)
    }

    /// Accepts only `retrospect://integration-connected?provider=<name>&status=<name>`.
    nonisolated static func parse(_ callback: URL) -> AccountSignInResult {
        guard callback.scheme?.lowercased() == callbackScheme, callback.host?.lowercased() == "integration-connected" else { return .failed }
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard let provider = items.first(where: { $0.name == "provider" })?.value, isName(provider),
              let status = items.first(where: { $0.name == "status" })?.value, isName(status) else { return .failed }
        return .finished(provider: provider, status: status)
    }

    /// The name rule `Routing.Parser` uses for this same callback: lowercase letters, digits, `_` and `-`, up to 40.
    nonisolated static func isName(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 40
            && value.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_" || $0 == "-") }
    }
}
