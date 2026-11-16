import Foundation

extension Routing {
    /// Reads an address into a destination. Pure: no state, no logging.
    enum Parser {
        /// The invite link: `<base>/i/<code>` (the path's `i` in either case, as the server and the app-link
        /// file accept it). Only the base's own scheme, host and port count. Also `retrospect://invite/<code>`,
        /// the link page's "open retrospect" button (#39). The code is normalised as `Session.InviteCode`
        /// does and must be exactly 8 or 13 characters.
        static func parse(_ url: URL, inviteBase: URL?) -> Destination? {
            switch url.scheme?.lowercased() {
            case "retrospect":
                parseApp(url)
            default:
                parseInvite(url, base: inviteBase)
            }
        }

        /// What an address that did not parse should be logged as.
        static func unknownKind(of url: URL, inviteBase: URL?) -> UnknownKind {
            if url.scheme?.lowercased() == "retrospect" {
                return .appLink
            }
            if let base = inviteBase, sameOrigin(url, base) {
                return .inviteHostLink
            }
            return .other
        }

        /// The Google sign-in's return address: the old Google flow owns it, so it is neither a
        /// destination nor an unknown link.
        static func isGoogleCallback(_ url: URL) -> Bool {
            url.scheme?.lowercased().hasPrefix("com.googleusercontent.apps.") == true
        }

        // MARK: retrospect://

        private static func parseApp(_ url: URL) -> Destination? {
            guard let host = url.host?.lowercased() else { return nil }
            let parts = url.pathComponents.filter { $0 != "/" }
            switch host {
            case "start-recording": return parts.isEmpty ? .startRecording : nil
            case "stop-recording": return parts.isEmpty ? .stopRecording : nil
            case "integration-connected": return parts.isEmpty ? integration(url) : nil
            case "brief": return brief(parts)
            case "entry", "episode", "guess": return record(host, parts)
            case "settings": return settings(parts)
            case "invite": return parts.count == 1 ? Session.InviteCode.normalise(parts[0]).map(Destination.invite) : nil
            default: return nil
            }
        }

        /// `entry`, `episode` or `guess`, then one UUID.
        private static func record(_ host: String, _ parts: [String]) -> Destination? {
            guard let id = id(parts) else { return nil }
            switch host {
            case "entry": return .entry(id: id)
            case "episode": return .episode(id: id)
            default: return .guess(id: id)
            }
        }

        private static func integration(_ url: URL) -> Destination? {
            let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard let provider = items.first(where: { $0.name == "provider" })?.value, isName(provider),
                  let status = items.first(where: { $0.name == "status" })?.value, isName(status) else { return nil }
            return .integrationConnected(provider: provider, status: status)
        }

        private static func brief(_ parts: [String]) -> Destination? {
            switch parts.count {
            case 0: .brief(id: nil)
            case 1: id(parts).map { .brief(id: $0) }
            default: nil
            }
        }

        private static func settings(_ parts: [String]) -> Destination? {
            switch parts.count {
            case 0: .settings(.root)
            case 1: Destination.SettingsPage(rawValue: parts[0]).map { .settings($0) }
            default: nil
            }
        }

        /// Exactly one path part, and it is a UUID (kept as written, lowercased).
        private static func id(_ parts: [String]) -> String? {
            guard parts.count == 1, UUID(uuidString: parts[0]) != nil else { return nil }
            return parts[0].lowercased()
        }

        /// A short name: lowercase letters, digits, `_` and `-`.
        private static func isName(_ value: String) -> Bool {
            !value.isEmpty && value.count <= 40
                && value.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "_" || $0 == "-") }
        }

        // MARK: https://<invite host>/i/<code>

        private static func parseInvite(_ url: URL, base: URL?) -> Destination? {
            guard let base, sameOrigin(url, base) else { return nil }
            let parts = url.pathComponents.filter { $0 != "/" }
            guard parts.count == 2, parts[0].lowercased() == "i", let code = Session.InviteCode.normalise(parts[1]) else { return nil }
            return .invite(code: code)
        }

        /// A code someone pasted on the invite gate (#39): the invite link from any host (the paste is theirs,
        /// like typing; only the code is kept), `retrospect://invite/<code>`, the bare code, or a message with
        /// the link inside it ("you're in → https://…/i/K7QM2XPA"). Nil otherwise. Pure: nothing is logged.
        static func pastedInviteCode(_ text: String) -> String? {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.count <= 500 else { return nil }
            if let code = Session.InviteCode.normalise(trimmed) {
                return code
            }
            if let url = URL(string: trimmed), let code = codeInLink(url) {
                return code
            }
            let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)
            let found = detector?.matches(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)) ?? []
            return found.lazy.compactMap { $0.url.flatMap(codeInLink) }.first
        }

        private static func codeInLink(_ url: URL) -> String? {
            switch url.scheme?.lowercased() {
            case "retrospect":
                if case let .invite(code) = parseApp(url) { return code }
                return nil
            case "https", "http":
                let parts = url.pathComponents.filter { $0 != "/" }
                guard url.host != nil, parts.count == 2, parts[0].lowercased() == "i" else { return nil }
                return Session.InviteCode.normalise(parts[1])
            default:
                return nil
            }
        }

        /// The port as the web sees it: an explicit default (`:443` for https, `:80` for http) is no port.
        private static func port(of url: URL) -> Int? {
            let scheme = url.scheme?.lowercased()
            if let port = url.port {
                return port == (scheme == "https" ? 443 : scheme == "http" ? 80 : -1) ? nil : port
            }
            return nil
        }

        private static func sameOrigin(_ url: URL, _ base: URL) -> Bool {
            guard let host = url.host?.lowercased(), host == base.host?.lowercased() else { return false }
            return url.scheme?.lowercased() == base.scheme?.lowercased() && port(of: url) == port(of: base)
        }
    }
}
