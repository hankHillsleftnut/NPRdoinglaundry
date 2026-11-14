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
        ("journal · 2 apr", "\"three weeks in and the boxes are still taped shut\""),
        ("journal · 19 apr", "\"cooked properly for the first time. the kitchen feels like mine\""),
        ("voice · 21 mar", "\"okay so the keys are in my hand, it's real\""),
        ("journal · 27 apr", "\"finally opened the last of the boxes tonight\""),
        ("calendar · 15 mar", "movers, 9 to 1"),
        ("journal · 3 mar", "\"second viewing. the light in the front room\""),
        ("mail · 12 mar", "your tenancy starts friday"),
        ("document · 14 mar", "Tenancy agreement, 22 Linden Street"),
        ("journal · 9 may", "\"haven't thought about the old flat in weeks\""),
        ("saved · 28 feb", "how to pack a kitchen in a day"),
        ("calendar · 1 mar", "viewing, linden street"),
        ("document · 8 mar", "Packing list and mover's quote"),
    ].enumerated().map { index, row in
        Flows.SourceResult(id: index + 1, meta: row.0, words: row.1, backsGuessOnly: false, open: nil)
    }
}
#endif
