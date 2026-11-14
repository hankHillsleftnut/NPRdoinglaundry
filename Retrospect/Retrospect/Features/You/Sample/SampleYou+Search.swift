//
//  SampleYou+Search.swift
//  V2.you: a search answer in the shape the brain really gives (five sentences, two-digit and double
//  citations, twelve sources), for the launcher's `cited` state. Made-up words about a made-up move;
//  nothing here is anyone's data. Sandbox (founder 27 Oct): debug builds only, never in the product.
//
import Foundation

#if DEBUG
extension SampleYou {
    static let moveQuestion = "tell me about the move"

    static func asksMove(_ question: String) -> Bool {
        question.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.init(charactersIn: "?"))) == moveQuestion
    }

    /// As the door answers: whole sentences, each with the numbers it rests on (the brain numbers
    /// sources by rank, so an answer cites 8 and 12 as readily as 1).
    static let moveAnswer = Flows.Answer(
        kind: .found,
        headline: [
            .init("You signed the lease on the Linden Street flat on 2025-03-14.", sources: [8]),
            .init("A later note says the boxes sat unopened for most of April.", sources: [1, 4]),
            .init("You wrote that the kitchen was the first room that felt like yours.", sources: [2]),
            .init("Nothing after May mentions the old place."),
            .init("Your packing list and the mover's quote are both from the week before.", sources: [12]),
        ],
        secondLine: nil,
        secondLineIsGuess: false,
        sources: moveSources
    )

    static let moveSources: [Flows.SourceResult] = [
        ("\"three weeks in and the boxes are still taped shut\"", "your note · apr 2025", nil),
        ("\"cooked properly for the first time. the kitchen feels like mine\"", "your note · apr 2025", nil),
        ("\"okay so the keys are in my hand, it's real\"", "voice note · mar 2025", nil),
        ("\"finally opened the last of the boxes tonight\"", "your note · apr 2025", nil),
        ("movers, 9 to 1", "calendar · mar 2025", nil),
        ("\"second viewing. the light in the front room\"", "your note · mar 2025", nil),
        ("Your tenancy starts Friday", "mail · mar 2025", nil),
        ("Tenancy agreement, 22 Linden Street", "doc · mar 2025", Flows.SourceOpen.source(kind: "entry", id: tenancy.id)),
        ("\"haven't thought about the old flat in weeks\"", "your note · may 2025", nil),
        ("How to pack a kitchen in a day", "saved link · feb 2025", nil),
        ("viewing, linden street", "calendar · mar 2025", nil),
        ("Packing list and mover's quote", "doc · mar 2025", nil),
    ].enumerated().map { index, row in
        Flows.SourceResult(id: index + 1, title: row.0, meta: row.1, backsGuessOnly: false, open: row.2)
    }

    /// A document as a source (YO-3, change 22): a name, a kind line and its text.
    static let tenancy = Flows.SourceEntry(
        id: "doc-tenancy",
        words: "This agreement is made on 14 March 2025 between the landlord and the tenant for the flat at 22 Linden Street.",
        meta: "doc · mar 2025",
        read: true,
        supports: [],
        title: "Tenancy agreement, 22 Linden Street"
    )
}
#endif
