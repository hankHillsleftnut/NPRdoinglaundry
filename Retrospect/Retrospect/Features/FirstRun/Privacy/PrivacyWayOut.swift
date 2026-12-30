//
//  PrivacyWayOut.swift
//  PV.privacy, ON-5: the two ways out under the "not now" line (App Review 5.1.1(v), 29 Dec). Someone who will not
//  agree to the companies' list could only stay on the page; now they can sign out or delete their account from it.
//  Nothing here is a second path: the sheet is settings' `SignOutSheet` on the same `SignOutFlowing` flow, the dialog
//  is settings' delete dialog on the same `AccountDeletionModel`, with settings' own words (`AccountSettingsPage`).
//  The host makes both (`LivePrivacyVisit`) and the page only shows them. An action with nothing behind it is left
//  out, never drawn as a dead control. Nothing here logs.
//
import SwiftUI

/// What the privacy page needs to offer the two ways out. Empty (the default) draws nothing.
struct PrivacyWayOut {
    /// The sign-out sheet's flow; nil (no action) while it is being made, and on pages with nobody signed in.
    var signOut: (any SignOutFlowing)?
    /// "apple", "google": named in the sheet.
    var provider: String?
    /// The protected deletion flow; nil leaves the action out.
    var deletion: AccountDeletionModel?
    /// Whether the dialog says apple's confirmation comes first (`asksApple(account:signedInWith:)`).
    var deleteAsksApple = true

    /// How many actions there are to draw.
    var count: Int {
        (signOut == nil ? 0 : 1) + (deletion == nil ? 0 : 1)
    }

    /// Neither way out is ready: nothing is drawn.
    var isEmpty: Bool {
        signOut == nil && deletion == nil
    }

    /// The dialog's second line names apple exactly when the deletion will ask apple: the settings page's decision
    /// (`Session.AccountDeletion.asksApple`), on the account's own word, else the stored provider.
    static func asksApple(account: Flows.Account?, signedInWith: Backend.Account.SignedInWith) -> Bool {
        let knownProvider = (account?.signedInWith).flatMap { $0 == .unknown ? nil : $0 }
        return Session.AccountDeletion.asksApple(
            needsAppleConfirmation: account?.needsAppleConfirmation, signedInWith: knownProvider ?? signedInWith
        )
    }
}

/// "sign out" and "delete account…": two quiet text actions, side by side as two of a kind, one under the other
/// when the words no longer fit on a line (large text). Each is a full 44 target.
struct PrivacyWayOutActions: View {
    let wayOut: PrivacyWayOut
    let signOut: () -> Void
    let delete: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            // each action carries its own side padding, so the words already sit apart
            HStack(spacing: RDimension.space0) { actions }
            VStack(spacing: RDimension.space0) { actions }
        }
        .accessibilityIdentifier("privacy.wayOut")
    }

    @ViewBuilder private var actions: some View {
        if wayOut.signOut != nil {
            RButton(title: AccountSettingsPage.signOutTitle, variant: .text, action: signOut)
                .accessibilityIdentifier("privacy.signOut")
        }
        if wayOut.deletion != nil {
            RButton(title: AccountSettingsPage.deleteRowTitle, variant: .text, action: delete)
                .accessibilityIdentifier("privacy.deleteAccount")
        }
    }
}

/// Draws the two flows over the page exactly as the settings page does: its sheet host, the sign-out sheet, and the
/// delete dialog. Always applied (an empty `PrivacyWayOut` presents nothing), so the page keeps one identity while
/// the host makes the flows.
struct PrivacyWayOutPresenting: ViewModifier {
    let wayOut: PrivacyWayOut
    @Binding var signingOut: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    func body(content: Content) -> some View {
        RSheetHost {
            content
                .background {
                    Color.clear.rSheet(isPresented: $signingOut, detent: SignOutSheet.detent(for: typeSize)) {
                        if let flow = wayOut.signOut {
                            SignOutSheet(flow: flow, provider: wayOut.provider) { signingOut = false }
                        }
                    }
                }
                .rDialog(isPresented: deleteShown) {
                    RDialog(
                        title: AccountSettingsPage.deleteQuestion,
                        line: AccountSettingsPage.deleteLine(asksApple: wayOut.deleteAsksApple),
                        confirmTitle: AccountSettingsPage.deleteConfirmTitle,
                        status: AccountSettingsPage.deleteStatus(wayOut.deletion?.state ?? .idle)
                    ) {
                        wayOut.deletion?.confirm()
                    } cancel: {
                        wayOut.deletion?.cancel()
                    }
                }
        }
    }

    private var deleteShown: Binding<Bool> {
        Binding(
            get: { wayOut.deletion?.showsDialog ?? false },
            set: { shown in
                if shown {
                    wayOut.deletion?.ask()
                } else {
                    wayOut.deletion?.cancel()
                }
            }
        )
    }
}

#if DEBUG
@MainActor
extension PrivacyWayOut {
    /// The launcher's ways out: nothing is sent anywhere and nobody is signed out.
    static func sample() -> PrivacyWayOut {
        PrivacyWayOut(signOut: SampleSignOutFlow(unsent: 0), provider: "apple", deletion: .sample(), deleteAsksApple: true)
    }
}
#endif
