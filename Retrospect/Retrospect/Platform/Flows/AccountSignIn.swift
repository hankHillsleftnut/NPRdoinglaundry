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

/// The real sheet: `ASWebAuthenticationSession` on the `retrospect` scheme, not ephemeral so an account the
/// person is already signed in to is reused.
@MainActor
final class SystemAccountSignIn: NSObject, AccountSignIn, ASWebAuthenticationPresentationContextProviding {
    static let callbackScheme = "retrospect"
    private var session: ASWebAuthenticationSession?

    func run(url: URL) async -> AccountSignInResult {
        await withCheckedContinuation { continuation in
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: Self.callbackScheme) { callback, error in
                continuation.resume(returning: Self.result(callback: callback, error: error))
            }
            session.prefersEphemeralWebBrowserSession = false
            session.presentationContextProvider = self
            self.session = session
            if !session.start() {
                self.session = nil
                continuation.resume(returning: .failed)
            }
        }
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
