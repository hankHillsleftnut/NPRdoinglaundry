//
//  InviteGateHost.swift
//  APP-ROOT: mounts the invite gate (PI1) and the tear (PI2) on the real doors. Signed out with a code
//  waiting, it opens at the promise and signs in on the page itself; signed in, it checks the waiting code
//  (or takes a typed one). It feeds the page the phone's connection, and tells the root when the person
//  presses "begin" (or was already in), which is the one moment the gate lets go. Until then the root keeps
//  the page up even though the tear has already made the person a member.
//  Change 39 (F149, F178): signed out with no code it opens at the ticket with empty tiles, the first thing a new
//  person sees. A typed code is asked of the public door; "already a member? sign in" and the waitlist hand to
//  the root's sign-in page (`signIn`).
//
import SwiftUI

struct InviteGateHost: View {
    /// Signed out, the person took one of the gate's doors: the root shows the sign-in page.
    var signIn: (FirstRunRoute.Door) -> Void = { _ in }
    /// Asked once when the page is made: true when the person left for the waitlist's sign-in and is back.
    var cameForWaitlist: () -> Bool = { false }
    /// "begin" pressed, or the person was already in: the root moves on to the journal.
    let finished: () -> Void
    @Environment(Platform.AppEnvironment.self) private var platform
    @State private var model: InviteModel?

    var body: some View {
        Group {
            if let model {
                InviteScreen(model: model)
                    .task { await model.watch(platform.reachability.changes()) }
                    .onChange(of: platform.invites.previewFace) { _, face in model.setPreview(face) }
                    // a link opened while the signed-out ticket is up: the promise, as a link always was
                    .onChange(of: platform.pendingInvite.hasCode) { _, has in
                        if has == true {
                            model.linkArrived(platform.invites.previewFace)
                        }
                    }
                    // access changes after the page is up (a renewal, a person let in): the page hears it
                    .task(id: access) {
                        if let access {
                            await model.startSignedIn(access: access)
                        }
                    }
            } else {
                RColor.backgroundCanvas.ignoresSafeArea()
            }
        }
        .recordsPage(model?.reported) // the gate, the waitlist or "you're in", by id (RecordsScreen.swift)
        .task {
            guard model == nil else { return }
            let made = Self.makeModel(platform: platform)
            made.onFinish = finished
            made.onSignIn = signIn
            // back from the waitlist's sign-in, still not let in: the sheet they asked for is open
            if cameForWaitlist(), access == .waitlisted {
                made.openWaitlist()
            }
            model = made
        }
    }

    private var access: Session.AccessState? {
        if case let .signedIn(_, access)? = platform.sessionState {
            access
        } else {
            nil
        }
    }

    /// The page for the session as it is now. Signed in: the typed ticket. Signed out: the promise when a code
    /// waits, else the typed ticket, signed out (change 39).
    static func makeModel(platform: Platform.AppEnvironment) -> InviteModel {
        let source = LiveInviteSource(
            center: platform.invites,
            pendingCode: { [pending = platform.pendingInvite] in await pending.code() },
            onBegin: {}
        )
        let signedIn = if case .signedIn? = platform.sessionState {
            true
        } else {
            false
        }
        return InviteModel(
            phase: phase(signedIn: signedIn, hasCode: platform.pendingInvite.hasCode), source: source, signIn: LiveSignIn(platform.signIn),
            preview: signedIn ? nil : platform.invites.previewFace, signedOut: !signedIn
        )
    }

    /// Where the page opens. An unread Keychain (`nil`) is treated as a code waiting: the promise shows no tiles
    /// and asks for nothing the person may already have given.
    static func phase(signedIn: Bool, hasCode: Bool?) -> InviteModel.Phase {
        signedIn || hasCode == false ? .typed : .promise
    }
}
