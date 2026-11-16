//
//  FirstDay.swift
//  FH.home, ON-13 first home (Paper p-J-0 1FI8-0): what the journal shows on the person's first day,
//  as plain values the page draws. The name comes from the account (Apple or Google sign-in) and
//  nowhere else: never from an onboarding answer (founder, 5 Nov). The card says what Retro has
//  learned (the You tab's understanding), never the person's answers back to them. Nothing here
//  logs: the words are the person's own.
//
import Foundation
import Observation

/// What first home says about the person: their name, from the account only (never from an answer).
struct SetupRecap: Equatable {
    /// "sam"; nil when the account has no usable name (the welcome then says "welcome.").
    let name: String?

    /// Paper's sample name, for the 1:1 still.
    static let paper = SetupRecap(name: "sam")

    /// The recap from the account's first name (Apple or Google sign-in), lowercased as the app writes.
    /// Blank, missing, or not a name (an Apple private relay address or id: an "@", a digit, no letters): no
    /// name, so the welcome says "welcome." and never borrows a word from anywhere else.
    static func make(accountName: String?) -> SetupRecap {
        SetupRecap(name: name(fromAccount: accountName))
    }

    /// The account's first name as the welcome shows it, or nil when there isn't a usable one.
    static func name(fromAccount accountName: String?) -> String? {
        let trimmed = accountName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !trimmed.isEmpty,
              trimmed.contains(where: \.isLetter),
              !trimmed.contains(where: { $0 == "@" || $0.isNumber }) else { return nil }
        return trimmed.lowercased(with: .current)
    }
}

/// What Retro has learned so far, read from the You tab's understanding (`GET /v2/you/understanding`),
/// as the first home card lists it. Empty until it loads, and left empty when it can't be read.
@Observable
final class FirstDayLearned {
    struct Area: Equatable, Identifiable {
        let title: String
        let lines: [String]
        var id: String {
            title
        }
    }

    private(set) var areas: [Area] = []
    /// F331: the welcome card has made its entrance (it plays once; this object lives as long as first home does).
    @ObservationIgnored var welcomed = false

    func set(_ known: Flows.WhatIKnow?) {
        areas = Self.areas(from: known)
    }

    /// The areas that hold answers, each answer as one line; quiet areas are left out.
    static func areas(from known: Flows.WhatIKnow?) -> [Area] {
        (known?.areas ?? []).compactMap { area in
            let lines = area.answers.map(\.answer)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            return lines.isEmpty ? nil : Area(title: area.title, lines: lines)
        }
    }
}

/// Everything first home adds to the journal page.
struct FirstDay {
    let recap: SetupRecap
    /// "the week you started · 2 min" (Paper 1FJN-0, verbatim: FH-Q3 A).
    var cardLine = FirstDay.paperCardLine
    /// Pop the card once (the first time a person sees first home).
    var celebrate = false
    /// The card plays the first episode (the host opens the player sheet).
    var play: () -> Void = {}
    /// What Retro learned, filled in by the host once it is read.
    var learned = FirstDayLearned()
    /// Tapping the learned card opens the You tab (nil outside the shell: the card is plain).
    var openYou: (() -> Void)?

    static let cardTitle = "your first episode is ready"
    static let paperCardLine = "the week you started · 2 min"
    static let welcomeLine = "this is your journal. say anything, any time; i'll keep it and find the threads."
    static let recapTitle = "here's what we learned about you"

    /// "welcome, sam." (1FJJ-0); "welcome." without a name.
    static func welcome(name: String?) -> String {
        name.map { "welcome, \($0)." } ?? "welcome."
    }
}
