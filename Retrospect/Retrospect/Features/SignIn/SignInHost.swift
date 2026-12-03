//
//  SignInHost.swift
//  APP-ROOT: mounts PI0 (the splash for a first-time phone, "welcome back" for one that has signed in here
//  before) on the real Sign in with Apple, and feeds it the phone's connection. The page needs no hand-off:
//  the session's new state is what moves the root on, and the root builds the next page fresh.
//
import SwiftUI

struct SignInHost: View {
    let returning: Bool
    /// Set when the person came here from the invite gate (change 39): "have an invite code?" goes back to it.
    var backToGate: (() -> Void)?
    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var model: SignInModel?

    var body: some View {
        Group {
            if let model {
                SignInScreen(model: model)
                    .task { await model.watch(platform.reachability.changes()) }
            } else {
                RColor.backgroundCanvas.ignoresSafeArea()
            }
        }
        .task {
            // B.signin-retry: the server may be asleep; wake it while the person reads the page, before any tap
            platform.signIn.warm()
            if model == nil {
                let made = SignInModel(look: returning ? .returning : .splash, coordinator: LiveSignIn(platform.signIn))
                made.onBackToGate = backToGate
                model = made
            }
        }
    }
}
