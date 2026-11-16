import Foundation
@testable import Retrospect
import Testing

/// #39 (F255, option A): one link carries the code into the app. The research's fixture
/// (state/research/invite-links-14nov.md §6) as far as the app can see it: every way a code arrives, and where
/// it lands. The cases the app never sees (the page in Safari, a used or capped code's neutral page) are the
/// backend's `invite-link-page.test.ts`; the ones only a phone can show (Safari typed, Instagram's browser,
/// the TestFlight install) are the founder's device check after G4–G6.
@MainActor
@Suite(.timeLimit(.minutes(1)))
struct InviteLinkTests {
    private static let api = URL(string: "https://retrospect-api.onrender.com")
    private static let quickly: @Sendable (Duration) async -> Void = { _ in }

    private final class Received: @unchecked Sendable {
        private let lock = NSLock()
        private var codes: [String] = []
        func add(_ code: String) { lock.withLock { codes.append(code) } }
        var all: [String] {
            lock.withLock { codes }
        }
    }

    /// How a code reaches the app.
    private enum Arrival {
        /// iOS hands the app a URL: a universal link (Messages, Mail, Notes), a re-tap after install, or the
        /// page's `retrospect://invite/<code>` button.
        case opened(String)
        /// The person taps the gate's Paste button with this on the pasteboard.
        case pasted(String)
    }

    private struct Case {
        let name: String
        let arrival: Arrival
        /// The code on the gate, or nil: nothing happens (no code, no request).
        let lands: String?
    }

    private static let fixture: [Case] = [
        Case(name: "1 Messages tap, app installed (universal link)", arrival: .opened("https://retrospect-api.onrender.com/i/K7QM2XPA"), lands: "K7QM2XPA"),
        Case(name: "2 Mail tap, app installed, the code as printed", arrival: .opened("https://retrospect-api.onrender.com/i/K7QM-2XPA"), lands: "K7QM2XPA"),
        Case(
            name: "3 Notes tap, app installed, an older 13 code",
            arrival: .opened("https://retrospect-api.onrender.com/i/7KQ2M9XD4RTAB"), lands: "7KQ2M9XD4RTAB"
        ),
        Case(name: "4 re-tap the link after installing", arrival: .opened("https://retrospect-api.onrender.com/i/k7qm2xpa"), lands: "K7QM2XPA"),
        Case(name: "5 the page's open-retrospect button", arrival: .opened("retrospect://invite/ABCD2345"), lands: "ABCD2345"),
        Case(name: "6 an uppercase path", arrival: .opened("https://retrospect-api.onrender.com/I/ABCD2345"), lands: "ABCD2345"),
        Case(name: "7 fresh TestFlight install, paste the copied link", arrival: .pasted("https://retrospect-api.onrender.com/i/K7QM2XPA"), lands: "K7QM2XPA"),
        Case(
            name: "8 paste the whole message the link came in",
            arrival: .pasted("you're in → https://retrospect-api.onrender.com/i/K7QM2XPA see you there"), lands: "K7QM2XPA"
        ),
        Case(name: "9 paste the bare code", arrival: .pasted(" k7qm-2xpa\n"), lands: "K7QM2XPA"),
        Case(name: "10 a bad code in the link", arrival: .opened("https://retrospect-api.onrender.com/i/NOTACODE1"), lands: nil),
        Case(name: "11 a bad code in the app link", arrival: .opened("retrospect://invite/UUUUUUUU"), lands: nil),
        Case(name: "12 paste something that isn't an invite", arrival: .pasted("https://example.com/hello"), lands: nil),
    ]

    @Test("the fixture: every installed case lands with 0 typing, every paste with 1 tap, a bad code with nothing")
    func fixtureLands() async throws {
        for item in Self.fixture {
            switch item.arrival {
            case let .opened(text):
                let received = Received()
                let router = Routing.Router(inviteBase: Self.api, log: Platform.Log.Recorder(), receiveInvite: { received.add($0) })
                try router.open(#require(URL(string: text)))
                await router.settled()
                #expect(received.all == (item.lands.map { [$0] } ?? []), "\(item.name)")
                #expect(router.pending == nil, "\(item.name): an invite never waits as a screen")
            case let .pasted(text):
                let source = ScriptedInviteSource()
                let model = InviteModel(phase: .typed, source: source, signIn: source, sleep: Self.quickly)
                #expect(model.paste([text]) == (item.lands != nil), "\(item.name)")
                await model.submitTyped()
                #expect(source.typedCodes == (item.lands.map { [$0] } ?? []), "\(item.name): checked once, by the counted door")
            }
        }
    }

    @Test("retrospect://invite/<code> is an invite; anything else under invite is not")
    func appScheme() throws {
        let parse = { (text: String) throws -> Routing.Destination? in
            try Routing.Parser.parse(#require(URL(string: text)), inviteBase: Self.api)
        }
        #expect(try parse("retrospect://invite/ABCD2345") == .invite(code: "ABCD2345"))
        #expect(try parse("retrospect://INVITE/abcd-2345") == .invite(code: "ABCD2345"))
        #expect(try parse("retrospect://invite/7kq2-m9xd-4rtab") == .invite(code: "7KQ2M9XD4RTAB"))
        for bad in ["retrospect://invite", "retrospect://invite/ABCD234", "retrospect://invite/ABCD2345/more", "retrospect://invite/UUUUUUUU"] {
            #expect(try parse(bad) == nil, "\(bad)")
        }
        #expect(try parse("https://retrospect-api.onrender.com/I/ABCD2345") == .invite(code: "ABCD2345"), "the path's i in either case")
        #expect(try parse("https://elsewhere.example/i/ABCD2345") == nil, "an opened link still has to be ours")
    }

    @Test("a paste only ever yields a code: links from any host, the app link, the bare code; never anything else")
    func pastedCodes() {
        #expect(Routing.Parser.pastedInviteCode("https://links.example/i/ABCD2345") == "ABCD2345", "the founder's own domain later")
        #expect(Routing.Parser.pastedInviteCode("retrospect://invite/ABCD2345") == "ABCD2345")
        #expect(Routing.Parser.pastedInviteCode("ABCD2345") == "ABCD2345")
        for junk in ["", "   ", "hello", "https://retrospect-api.onrender.com/privacy", "https://x.example/i/ABCD2345/more", "mailto:a@b.c",
                     String(repeating: "A", count: 600)] {
            #expect(Routing.Parser.pastedInviteCode(junk) == nil, "\(junk.prefix(30))")
        }
    }

    @Test("a paste replaces what was half typed and counts as one whole paste; off the typed ticket it does nothing")
    func pasteOnTheGate() async {
        let source = ScriptedInviteSource()
        let model = InviteModel(phase: .typed, source: source, signIn: source, sleep: Self.quickly)
        model.setCode("ZZZ")
        #expect(model.paste(["https://retrospect-api.onrender.com/i/K7QM2XPA"]))
        await model.submitTyped()
        #expect(source.typedCodes == ["K7QM2XPA"])
        #expect(!model.paste(["not an invite"]), "nothing changes for junk")

        let promise = InviteModel(phase: .promise, source: source, signIn: source, sleep: Self.quickly)
        #expect(!promise.paste(["ABCD2345"]), "only the typed ticket takes a paste")
    }

    @Test("the invite domain comes from the build setting, the API host by default; local stays local")
    func inviteBase() {
        let info: [String: Any] = ["CFBundleShortVersionString": "1.0", "CFBundleVersion": "1"]
        let base = { (domain: String?, env: Backend.Environment) in
            var with = info
            with[Backend.Configuration.inviteDomainKey] = domain
            return Backend.Configuration.resolve(env, info: with, isRelease: false).inviteBase.absoluteString
        }
        #expect(base("retrospect-api.onrender.com", .production) == "https://retrospect-api.onrender.com")
        #expect(base("Links.Example.com", .production) == "https://links.example.com", "G5: his own domain")
        #expect(base(nil, .production) == "https://retrospect-api.onrender.com", "missing: the API host")
        for broken in ["$(INVITE_LINK_DOMAIN)", "", "links.example.com/i", "links.example.com:8443", "https://links.example.com", "localhost"] {
            #expect(base(broken, .production) == "https://retrospect-api.onrender.com", "\(broken)")
        }
        #expect(base("links.example.com", .local) == "http://localhost:3000", "local links stay on this Mac")
    }
}
