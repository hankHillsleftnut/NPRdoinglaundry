//
//  LegalLinks.swift
//  FR.b6.paywall: the privacy and terms links, read from the app's plist.
//  TestFlight audit H2 (F626, 3 Dec): one value sets both. `LegalSiteURL` is the site that hosts the two pages, and
//  the links are its `/privacy` and `/terms`; `PrivacyPolicyURL` or `TermsURL`, when set, overrides that one page.
//  https only; a missing, empty, non-https or non-URL value gives nil for that one, and the places that show the
//  links (sign in, settings, the first run's privacy page) leave it out or keep the word as plain text.
//
import Foundation

struct LegalLinks: Equatable {
    let privacy: URL?
    let terms: URL?

    init(info: [String: Any]?) {
        let site = Self.url(info?["LegalSiteURL"])
        privacy = Self.url(info?["PrivacyPolicyURL"]) ?? site?.appending(path: "privacy")
        terms = Self.url(info?["TermsURL"]) ?? site?.appending(path: "terms")
    }

    /// Whether there is anything to link to.
    var isEmpty: Bool {
        privacy == nil && terms == nil
    }

    static var main: LegalLinks { LegalLinks(info: Bundle.main.infoDictionary) }

    private static func url(_ value: Any?) -> URL? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text), url.scheme?.lowercased() == "https", url.host?.isEmpty == false
        else { return nil }
        return url
    }
}
