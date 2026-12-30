import Foundation
@testable import Retrospect
import Testing

/// A reading the test ends by hand: `finish()` makes `read()` return true; `stop()` makes it
/// return false. Counts the stops.
@MainActor
private final class HeldReadAloud: PrivacyReadAloud {
    private var continuation: CheckedContinuation<Bool, Never>?
    private(set) var stops = 0
    private(set) var isReading = false

    func read() async -> Bool {
        isReading = true
        return await withCheckedContinuation { continuation = $0 }
    }

    func finish() {
        isReading = false
        continuation?.resume(returning: true)
        continuation = nil
    }

    func stop() {
        stops += 1
        isReading = false
        continuation?.resume(returning: false)
        continuation = nil
    }
}

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PrivacyModelTests {
    @MainActor
    private final class Exits {
        var advances = 0
        var backs = 0
    }

    private let exits = Exits()
    private let reading = HeldReadAloud()
    private let policy = URL(string: "https://example.test/privacy")

    private func make(policyURL: URL? = URL(string: "https://example.test/privacy")) -> PrivacyModel {
        let exits = exits
        return PrivacyModel(
            readAloud: reading,
            policyURL: policyURL,
            onAdvance: { exits.advances += 1 },
            onBack: { exits.backs += 1 }
        )
    }

    private func settle(_ condition: () -> Bool) async {
        for _ in 0 ..< 400 where !condition() {
            await Task.yield()
            try? await Task.sleep(for: .milliseconds(1))
        }
    }

    // MARK: Only "i agree" moves on (F53; App Review 5.1.2(i))

    @Test("the end of Retro's reading never moves the page on")
    func readingEndsNothingMoves() async {
        let model = make()
        let run = Task { await model.run() }
        await settle { reading.isReading }
        reading.finish()
        await run.value
        #expect(exits.advances == 0)
        #expect(model.phase == .reading)
    }

    @Test("i agree moves on once, stops Retro, and nothing after it fires")
    func agreeMovesOnOnce() async {
        let model = make()
        let run = Task { await model.run() }
        await settle { reading.isReading }
        model.agree()
        model.agree()
        model.back()
        model.notNow()
        await run.value
        #expect(exits.advances == 1)
        #expect(exits.backs == 0)
        #expect(reading.stops == 1)
        #expect(model.hasLeft)
        #expect(!model.hasDeclined)
    }

    @Test("not now moves nothing: the page stays, says why, and i agree still moves on")
    func notNowStays() {
        let model = make()
        #expect(!model.hasDeclined)
        model.notNow()
        #expect(model.hasDeclined)
        #expect(!model.hasLeft)
        #expect(exits.advances == 0)
        #expect(exits.backs == 0)
        model.agree()
        #expect(exits.advances == 1)
        #expect(model.hasLeft)
    }

    @Test("a way out opening (sign out, delete account) stops Retro and moves nothing; i agree still moves on after it")
    func wayOutStopsTheReading() async {
        let model = make()
        let run = Task { await model.run() }
        await settle { reading.isReading }
        model.notNow()
        model.wayOutOpened()
        await run.value
        #expect(reading.stops == 1)
        #expect(!reading.isReading)
        #expect(!model.hasLeft)
        #expect(model.hasDeclined)
        #expect(exits.advances == 0)
        #expect(exits.backs == 0)
        // they closed the sheet or kept the account: the agreement is still there to give
        model.agree()
        #expect(exits.advances == 1)
        // and a page that has moved on never reaches for the voice again
        model.wayOutOpened()
        #expect(reading.stops == 2, "only i agree's own stop")
    }

    @Test("with no way back (the first run: it is the first page) back does nothing and i agree still moves on")
    func noWayBack() {
        let exits = exits
        let model = PrivacyModel(readAloud: reading, policyURL: policy, onAdvance: { exits.advances += 1 })
        #expect(!model.hasBack)
        model.back()
        #expect(!model.hasLeft)
        model.agree()
        #expect(exits.advances == 1)
        #expect(exits.backs == 0)
    }

    @Test("back reports once and nothing moves on after it")
    func backOnce() {
        let model = make()
        #expect(model.hasBack)
        model.back()
        model.back()
        model.agree()
        #expect(exits.backs == 1)
        #expect(exits.advances == 0)
    }

    @Test("the page going off screen stops Retro and moves nothing; back on screen it reads again")
    func offScreen() async {
        let model = make()
        let run = Task { await model.run() }
        await settle { reading.isReading }
        model.pageLeft()
        await run.value
        #expect(model.phase == .offScreen)
        #expect(exits.advances == 0)
        let again = Task { await model.run() }
        await settle { reading.isReading }
        #expect(model.phase == .reading)
        reading.finish()
        await again.value
        #expect(exits.advances == 0)
    }

    // MARK: The policy link

    @Test("the policy opens and closes without moving the page")
    func policySheet() {
        let model = make()
        #expect(model.hasPolicy)
        #expect(model.policy == policy)
        model.openPolicy()
        #expect(model.isPolicyOpen)
        model.policyClosed()
        #expect(!model.isPolicyOpen)
        #expect(exits.advances == 0)
    }

    @Test("with no policy destination the link is hidden and the sheet never opens")
    func noPolicy() {
        let model = make(policyURL: nil)
        #expect(!model.hasPolicy)
        model.openPolicy()
        #expect(!model.isPolicyOpen)
    }

    @Test("the policy is the paywall's privacy destination: the plist's PrivacyPolicyURL, https only")
    func sameDestinationAsPaywall() {
        let legal = LegalLinks(info: ["PrivacyPolicyURL": "https://example.test/privacy", "TermsURL": "https://example.test/terms"])
        #expect(PaywallPage.url(for: "privacy", in: legal) == legal.privacy)
        #expect(PrivacyModel.policyURL == LegalLinks.main.privacy)
    }

    // MARK: Words

    @Test("the page comes before the first question, so its bar is empty, as the first question's is; a range is clamped to 0…1")
    func progress() {
        // App Review 5.1.2(i), 29 Dec: privacy is the run's first page (it followed the first part's last question, change 44)
        #expect(PrivacyModel.progress == FlowProgress(from: 0, to: 0))
        #expect(FlowProgress(from: -1, to: 2) == FlowProgress(from: 0, to: 1))
    }

    @Test("the copy: Paper's title and link; the button is an agreement, with a quiet not now that says why (App Review 5.1.2(i))")
    func copy() {
        #expect(PrivacyModel.title == "what you tell me stays yours.")
        #expect(PrivacyModel.policyLink == "read the privacy policy")
        #expect(PrivacyModel.agreeTitle == "i agree")
        #expect(PrivacyModel.notNowTitle == "not now")
        #expect(PrivacyModel.notNowLine == "retro can't work without these companies. agree whenever you're ready.")
        #expect(PrivacyModel.body.contains("i send it to these companies"), "what is agreed to is said plainly")
        #expect(PrivacyModel.arrival == "privacy. what you tell me stays yours.")
        let words = [
            PrivacyModel.title, PrivacyModel.body, PrivacyModel.policyLink, PrivacyModel.agreeTitle, PrivacyModel.notNowTitle,
            PrivacyModel.notNowLine,
        ] + PrivacyModel.providers.map(\.line)
        #expect(words.allSatisfy { !$0.contains("\u{2014}") && $0 == $0.lowercased() }, "lowercase, no long dashes")
    }

    @Test("audit H5: the page names every outside AI company and what each is sent; no unnamed \"trusted companies\"")
    func providers() {
        #expect(PrivacyModel.providers.map(\.name) == ["openai and anthropic", "elevenlabs", "perplexity", "supadata"])
        #expect(PrivacyModel.providers.allSatisfy { !$0.sees.isEmpty })
        #expect(!PrivacyModel.body.contains("trusted companies"))
        #expect(PrivacyModel.providers[0].line == "openai and anthropic · what you write, say and connect, health too if you connect it")
    }

    /// Every version of the companies' list people have agreed to, word for word. Never edit a row. A change to
    /// `PrivacyModel.providers` (a company, or what one is sent) is a new row here under the next number, and
    /// `PrivacyModel.consentVersion` moves to that number, so the agreement kept on each phone no longer matches
    /// and the first run asks again.
    private static let agreedLists: [Int: [String]] = [
        1: [
            "openai and anthropic · what you write, say and connect, health too if you connect it",
            "elevenlabs · what i say back to you, to speak it",
            "perplexity · questions drawn from what you tell me, and the public handles you give me",
            "supadata · links to youtube videos you save, to read what is said in them",
        ],
    ]

    @Test("App Review 5.1.2(i): the companies' list can't change without a new version, so nobody's agreement covers a list they never saw")
    func providersAreVersioned() {
        #expect(
            Self.agreedLists[PrivacyModel.consentVersion] == PrivacyModel.providers.map(\.line),
            "the list changed: add it to agreedLists under the next number and raise PrivacyModel.consentVersion to it"
        )
        // every version from the first to this one is on record, and no two are the same list
        #expect(Set(Self.agreedLists.keys) == Set(1 ... PrivacyModel.consentVersion))
        #expect(Set(Self.agreedLists.values).count == Self.agreedLists.count)
    }
}
