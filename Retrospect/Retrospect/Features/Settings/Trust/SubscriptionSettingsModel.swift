//
//  SubscriptionSettingsModel.swift
//  ST-9 "your plan" (contract 06 §7): the two subscription rows, for real. "manage subscription" opens Apple's
//  own sheet in the app, or Apple's subscriptions page when the sheet can't show (Guideline 3.1.2: people can
//  manage and cancel). "restore purchases" asks Apple on its tap, hands each current subscription to the server,
//  reads the account again, and says what came of it (Guideline 3.1.1). Access always comes from the server;
//  nothing here unlocks anything. Apart from the view so each outcome is tested.
//
import Foundation
import Observation

@MainActor @Observable
final class SubscriptionSettingsModel {
    enum RestoreState: Equatable {
        case idle
        case restoring
        case done(Flows.Restore)
    }

    /// Apple's subscriptions page, for when the in-app sheet can't show.
    static let manageFallback = URL(string: "https://apps.apple.com/account/subscriptions")

    private(set) var restoreState: RestoreState = .idle

    @ObservationIgnored private let paywall: any Flows.Paywall
    @ObservationIgnored private let showManage: () async -> Bool
    @ObservationIgnored private let refreshAccount: () async -> Void
    @ObservationIgnored private var managing = false

    /// `showManage` shows Apple's manage-subscriptions sheet and says whether it could; `refreshAccount` reads
    /// `GET /v2/account` again after a restore.
    init(paywall: any Flows.Paywall, showManage: @escaping () async -> Bool, refreshAccount: @escaping () async -> Void = {}) {
        self.paywall = paywall
        self.showManage = showManage
        self.refreshAccount = refreshAccount
    }

    /// "manage subscription": Apple's sheet; when it can't show, `open` gets Apple's subscriptions page.
    func manage(open: (URL) -> Void) async {
        guard !managing else { return }
        managing = true
        let shown = await showManage()
        managing = false
        if !shown, let url = Self.manageFallback {
            open(url)
        }
    }

    /// "restore purchases". A second tap while it runs does nothing; a tap after an answer asks again.
    func restore() async {
        guard restoreState != .restoring else { return }
        restoreState = .restoring
        let outcome = await paywall.restore()
        if outcome == .restored {
            await refreshAccount()
        }
        // the person closed Apple's sign-in: the row goes back to how it was, nothing is said
        restoreState = outcome == .cancelled ? .idle : .done(outcome)
    }

    /// The row's second line: what restore is doing, or what it came to; nil at rest.
    var restoreLine: String? {
        switch restoreState {
        case .idle: nil
        case .restoring: "restoring"
        case let .done(outcome): Self.line(for: outcome)
        }
    }

    /// Restore failed in a way a second tap can fix: the line is shown as an error.
    var restoreFailed: Bool {
        if case .done(.failed) = restoreState {
            return true
        }
        return false
    }

    var isRestoring: Bool {
        restoreState == .restoring
    }

    static func line(for outcome: Flows.Restore) -> String? {
        switch outcome {
        case .restored: "restored. you're all set."
        case .nothing: "nothing to restore on this apple id."
        case .otherAccount: "this apple id's plan belongs to another retro account."
        case .cancelled: nil
        case .offline: "you're offline. try again when you're back."
        case .failed: "couldn't restore. tap to try again."
        }
    }
}

extension SubscriptionSettingsModel {
    /// The live rows for one signed-in person: their paywall, Apple's sheet, and their account read again.
    static func live(_ person: Platform.PersonStack) -> SubscriptionSettingsModel {
        let paywall = person.paywall
        let account = person.accountData
        return SubscriptionSettingsModel(
            paywall: paywall,
            showManage: { await paywall.manageSubscriptions() },
            refreshAccount: { await account.refresh() }
        )
    }
}
