//
//  AccountPresenter.swift
//  LO.move: whether the account page (the one place to Log Out) is up, and the environment action any
//  screen calls to open it (the drawer's foot, the journal's drawer button). The default does nothing, so a
//  page mounted alone has an inert button. The root that owns the one `LiveAccountPage` cover sets it.
//
import SwiftUI

/// A class, so a button built once with its page always reaches the same state.
@MainActor @Observable
final class AccountPresenter {
    var isShown = false

    /// Open the page; a second call while it is up does nothing.
    func show() {
        guard !isShown else { return }
        isShown = true
    }

    func dismiss() {
        isShown = false
    }
}

extension EnvironmentValues {
    /// Opens the account page. Default: nothing.
    @Entry var openAccount: () -> Void = {}
}
