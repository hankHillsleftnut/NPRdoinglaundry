import Foundation
@testable import Retrospect
import Testing

/// FR.b6.paywall: fixed prices that charge nothing.
@MainActor
struct FixedPricePaywallTests {
    @Test("the offer is $24.99 a month, $239.99 a year, save 20%")
    func offer() async throws {
        let offer = try #require(try? await FixedPricePaywall().offer().get())
        #expect(offer.monthly.displayPrice == "$24.99")
        #expect(offer.yearly.displayPrice == "$239.99")
        #expect(offer.saving == "save 20%")
    }

    @Test("either plan subscribes at once, and a model on it leaves exactly once")
    func chooseLeavesOnce() async throws {
        let paywall = FixedPricePaywall()
        let offer = try #require(try? await paywall.offer().get())
        #expect(await paywall.choose(offer.monthly) == .subscribed)
        #expect(await paywall.choose(offer.yearly) == .subscribed)
        var done = 0
        let model = PaywallModel(paywall: paywall) { _ in done += 1 }
        await model.load()
        await model.choose(.yearly)
        #expect(done == 1)
        guard case .left = model.phase else {
            Issue.record("did not leave")
            return
        }
    }

    @Test("source fence: no DEBUG, no StoreKit, no store calls or sample paywall in non-DEBUG app source")
    func fence() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Retrospect")
        let provider = try String(contentsOf: app.appendingPathComponent("Features/FirstRun/Paywall/FixedPricePaywall.swift"), encoding: .utf8)
        #expect(!provider.contains("#if DEBUG"))
        #expect(!provider.contains("import StoreKit"))
        let files = try #require(FileManager.default.enumerator(at: app, includingPropertiesForKeys: nil))
        for case let file as URL in files where file.pathExtension == "swift" {
            let text = try String(contentsOf: file, encoding: .utf8)
            for word in ["Product.products", "AppStore.sync"] {
                #expect(!text.contains(word), "\(file.lastPathComponent) names \(word)")
            }
            if file.lastPathComponent != "SamplePaywall.swift", file.lastPathComponent != "FirstRunScreens+Launcher.swift", file.lastPathComponent != "Paywall.swift", file.lastPathComponent != "PaywallPage.swift" {
                let live = text.components(separatedBy: "#if DEBUG").first ?? text
                #expect(!live.contains("SamplePaywall("), "\(file.lastPathComponent) builds the sample paywall outside DEBUG")
            }
        }
    }
}

struct LegalLinksTests {
    @Test("two https keys give two URLs; a bad one is nil and keeps the other")
    func links() {
        let both = LegalLinks(info: ["PrivacyPolicyURL": "https://example.com/p", "TermsURL": "https://example.com/t"])
        #expect(both.privacy?.absoluteString == "https://example.com/p")
        #expect(both.terms?.absoluteString == "https://example.com/t")
        let http = LegalLinks(info: ["PrivacyPolicyURL": "http://example.com/p", "TermsURL": "https://example.com/t"])
        #expect(http.privacy == nil)
        #expect(http.terms != nil)
        let missing = LegalLinks(info: ["TermsURL": ""])
        #expect(missing.privacy == nil && missing.terms == nil)
        #expect(LegalLinks(info: ["PrivacyPolicyURL": "not a url", "TermsURL": 3]).privacy == nil)
        #expect(LegalLinks(info: nil) == LegalLinks(info: [:]))
        #expect(LegalLinks(info: nil).isEmpty)
    }

    @Test("audit H2: one site value gives both pages; a page's own key overrides it; no site and no keys gives none")
    func site() {
        let site = LegalLinks(info: ["LegalSiteURL": "https://example.com"])
        #expect(site.privacy?.absoluteString == "https://example.com/privacy")
        #expect(site.terms?.absoluteString == "https://example.com/terms")
        let override = LegalLinks(info: ["LegalSiteURL": "https://example.com", "TermsURL": "https://other.example.com/t"])
        #expect(override.privacy?.absoluteString == "https://example.com/privacy")
        #expect(override.terms?.absoluteString == "https://other.example.com/t")
        #expect(LegalLinks(info: ["LegalSiteURL": "http://example.com"]).isEmpty)
        #expect(LegalLinks(info: ["LegalSiteURL": ""]).isEmpty)
        #expect(LegalLinks(info: ["LegalSiteURL": "https://example.com/"]).privacy?.absoluteString == "https://example.com/privacy")
    }

    @Test("audit H2: the sign-in legal line links terms and privacy only when their pages are set")
    @MainActor
    func signInLine() {
        let none = SignInModel.legalLine(LegalLinks(info: nil))
        #expect(String(none.characters) == SignInModel.legal)
        #expect(none.runs.allSatisfy { $0.link == nil })
        let both = SignInModel.legalLine(LegalLinks(info: ["LegalSiteURL": "https://example.com"]))
        #expect(String(both.characters) == SignInModel.legal)
        let links = both.runs.compactMap { run in run.link.map { (String(both[run.range].characters), $0.absoluteString) } }
        #expect(links.map(\.0) == ["terms", "privacy"])
        #expect(links.map(\.1) == ["https://example.com/terms", "https://example.com/privacy"])
    }
}
