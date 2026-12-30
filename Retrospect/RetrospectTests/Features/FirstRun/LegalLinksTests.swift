import Foundation
@testable import Retrospect
import Testing

/// FR.b6.paywall: the privacy and terms links the paywall, sign in and settings open.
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
