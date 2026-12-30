//
//  SaySomethingPresenter.swift
//  Where "what's going on?" comes together: the sheet on the tab's sheet host, the short thanks as a toast once
//  the server has the note, and `openSaySomething` in the environment so a settings row can open it. It rides
//  with `.sendReport()`, so the two ways to reach us sit on the same pages. The model lives here, not in the
//  sheet: closing the sheet by accident keeps the words for as long as the page under it is up.
//
import SwiftUI

@MainActor @Observable
final class SaySomethingCoordinator {
    var isPresented = false
    var toast: RToastItem?
    private(set) var model: SaySomethingModel?
    private var sender: (any Flows.NoteSending)?

    /// The sender to write through; nil (signed out) leaves nothing to open. The same sender again keeps the
    /// model, and so the words.
    func attach(_ sender: (any Flows.NoteSending)?) {
        guard sender !== self.sender else { return }
        self.sender = sender
        model = sender.map { sender in
            SaySomethingModel(sender: sender) { [weak self] in self?.sent() }
        }
        if model == nil {
            isPresented = false
        }
    }

    var canOpen: Bool {
        model != nil
    }

    func open() {
        guard model != nil, !isPresented else { return }
        isPresented = true
    }

    private func sent() {
        isPresented = false
        toast = RToastItem(message: SaySomethingCopy.sent, symbol: "checkmark")
    }
}

private struct SaySomethingPresenter: ViewModifier {
    let bottomInset: CGFloat
    /// The lab's and previews' sender; nil in the app, where the live one is made from the platform.
    @Environment(\.noteSender) private var injected
    @Environment(Platform.AppEnvironment.self) private var platform: Platform.AppEnvironment?
    @State private var coordinator = SaySomethingCoordinator()
    @State private var live: Platform.Diagnostics.LiveNoteSender?

    func body(content: Content) -> some View {
        @Bindable var coordinator = coordinator
        let open: (() -> Void)? = coordinator.canOpen ? { coordinator.open() } : nil
        content
            .environment(\.openSaySomething, open)
            .rSheet(isPresented: $coordinator.isPresented, detent: .full) {
                if let model = coordinator.model {
                    SaySomethingSheet(model: model)
                }
            }
            .rToast($coordinator.toast, bottomInset: bottomInset)
            .onChange(of: personID, initial: true) {
                // one sender for each person signed in: a renewal keeps it (and the words), a sign-out drops it
                if let injected {
                    coordinator.attach(injected)
                } else {
                    live = platform.flatMap { Platform.Diagnostics.LiveNoteSender.make(for: $0) }
                    coordinator.attach(live)
                }
            }
    }

    /// Who is signed in, as far as a note is concerned.
    private var personID: String? {
        guard case let .signedIn(userID, _)? = platform?.sessionState else { return nil }
        return userID
    }
}

extension View {
    /// "what's going on?": its sheet, its toast and `openSaySomething`, for the tab this view roots.
    func saySomething(bottomInset: CGFloat) -> some View {
        modifier(SaySomethingPresenter(bottomInset: bottomInset))
    }
}
