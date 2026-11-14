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

    /// As the app shows it: whole sentences, each with the numbers it rests on; the sources the answer
    /// uses are numbered in the order it cites them and lead, the ones it only read follow.
    static let moveAnswer = Flows.Answer(
        kind: .found,
        headline: [
            .init("You signed the lease on the Linden Street flat on 14 March 2025.", sources: [1]),
            .init("A later note says the boxes sat unopened for most of April.", sources: [2, 3]),
            .init("You wrote that the kitchen was the first room that felt like yours.", sources: [4]),
            .init("Nothing after May mentions the old place."),
            .init("Your packing list and the mover's quote are both from the week before.", sources: [5]),
        ],
        secondLine: nil,
        secondLineIsGuess: false,
        sources: moveSources
    )

    private static func row(_ id: String, _ number: Int?, _ title: String, _ meta: String, _ symbol: String, open: Flows.SourceOpen? = nil) -> Flows
        .SourceResult {
        Flows.SourceResult(id: "entry:" + id, number: number, title: title, meta: meta, symbol: symbol, open: open)
    }

    static let moveSources: [Flows.SourceResult] = [
        row("tenancy", 1, "Tenancy agreement, 22 Linden Street", "doc · mar 2025", "doc.text", open: .source(kind: "entry", id: tenancy.id)),
        row("boxes", 2, "\"three weeks in and the boxes are still taped shut\"", "your note · apr 2025", "pencil"),
        row("last-boxes", 3, "\"finally opened the last of the boxes tonight\"", "your note · apr 2025", "pencil"),
        row("kitchen", 4, "\"cooked properly for the first time. the kitchen feels like mine\"", "your note · apr 2025", "pencil"),
        row("packing", 5, "Packing list and mover's quote", "doc · mar 2025", "doc.text", open: .source(kind: "entry", id: moveNotes.id)),
        row("keys", nil, "\"okay so the keys are in my hand, it's real\"", "voice note · mar 2025", "waveform"),
        row("movers", nil, "movers, 9 to 1", "calendar · mar 2025", "calendar"),
        row("viewing", nil, "\"second viewing. the light in the front room\"", "your note · mar 2025", "pencil"),
        row("mail", nil, "Your tenancy starts Friday", "mail · mar 2025", "envelope"),
        row("old-flat", nil, "\"haven't thought about the old flat in weeks\"", "your note · may 2025", "pencil"),
        row("saved", nil, "How to pack a kitchen in a day", "saved link · feb 2025", "link"),
        row("viewing-cal", nil, "viewing, linden street", "calendar · mar 2025", "calendar"),
    ]

    /// What the fast list finds for the same question: the same sources in the search's own order, with
    /// no numbers yet, less two the answer's wider search adds, plus one it drops.
    static let moveFound: [Flows.SourceResult] = {
        let order = ["boxes", "keys", "tenancy", "kitchen", "movers", "viewing", "mail", "last-boxes", "old-flat", "viewing-cal"]
        let found = order.compactMap { id in moveSources.first { $0.id == "entry:" + id } }.map {
            Flows.SourceResult(id: $0.id, number: nil, title: $0.title, meta: $0.meta, symbol: $0.symbol, open: $0.open)
        }
        return found + [row("boxes-list", nil, "Box labels, by room", "doc · mar 2025", "doc.text")]
    }()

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
