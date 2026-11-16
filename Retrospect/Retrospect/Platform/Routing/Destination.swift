import Foundation

extension Routing {
    /// Where a link, a widget, a shortcut or (later) a notification asks the app to go.
    /// A closed list: anything that is not one of these is not a destination.
    enum Destination: Sendable, Equatable {
        case invite(code: String)
        case startRecording
        case stopRecording
        /// The OAuth return (`retrospect://integration-connected?provider=…&status=…`).
        case integrationConnected(provider: String, status: String)
        /// `nil` is today's.
        case brief(id: String?)
        case entry(id: String)
        case episode(id: String)
        case guess(id: String)
        case settings(SettingsPage)

        enum SettingsPage: String, Sendable, CaseIterable {
            case root, brief, account, subscription, privacy
        }

        /// The route the old screens still act on alone, in `RetrospectApp.onOpenURL` (the sync).
        /// The router recognises it and leaves the doing to that branch, so it never acts twice.
        /// L-live: start and stop recording now also wait for the new shell, which records through
        /// the capture controller (the old branches only touch the old screens, which the new root never shows).
        var isHandledByOldScreens: Bool {
            switch self {
            case .integrationConnected: true
            default: false
            }
        }
    }

    /// What kind of address an unrecognised link was. Logged instead of the address itself.
    enum UnknownKind: String, Sendable, CaseIterable {
        /// A `retrospect://` address that is not a route.
        case appLink
        /// An `https` address on the invite host that is not an invite.
        case inviteHostLink
        /// Anything else.
        case other
    }
}
