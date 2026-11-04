@testable import Retrospect
import SwiftUI
import Testing

/// LO.move: the account page's presenter and the `openAccount` action.
@MainActor
struct AccountPresenterTests {
    @Test("show opens, dismiss closes, a second show while up is a no-op")
    func showAndDismiss() {
        let presenter = AccountPresenter()
        #expect(!presenter.isShown)
        presenter.show()
        #expect(presenter.isShown)
        presenter.show()
        #expect(presenter.isShown)
        presenter.dismiss()
        #expect(!presenter.isShown)
    }

    @Test("openAccount defaults to an inert action")
    func defaultIsInert() {
        EnvironmentValues().openAccount()
    }

    @Test("an environment can carry the presenter's action")
    func environmentCarriesAction() {
        let presenter = AccountPresenter()
        var values = EnvironmentValues()
        values.openAccount = { presenter.show() }
        values.openAccount()
        #expect(presenter.isShown)
    }
}
