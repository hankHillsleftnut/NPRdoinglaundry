//
//  LegalLinks.swift
//  FR.b6.paywall: the privacy and terms links, read from the app's plist (`PrivacyPolicyURL`, `TermsURL`).
//  https only; a missing, empty, non-https or non-URL value gives nil for that one and the word stays plain text.
//
import Foundation

struct LegalLinks: Equatable {
    let privacy: URL?
    let terms: URL?

    init(info: [String: Any]?) {
        privacy = Self.url(info?["PrivacyPolicyURL"])
        terms = Self.url(info?["TermsURL"])
    }

    static var main: LegalLinks { LegalLinks(info: Bundle.main.infoDictionary) }

    private static func url(_ value: Any?) -> URL? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
              let url = URL(string: text), url.scheme?.lowercased() == "https", url.host?.isEmpty == false
        else { return nil }
        return url
    }
}
