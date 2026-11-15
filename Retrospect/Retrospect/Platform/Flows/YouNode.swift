//
//  YouNode.swift
//  V2.you · YO-4: one node of your map in its sheet (Paper 1GC2-0 "a person"): what Retro believes about it,
//  what that rests on, what it is linked to. (The guess state is not drawn: not built, founder 27 Oct, YO-D12.)
//
import Foundation

extension Flows {
    /// One thing a belief rests on (c:evidence-row/rest): where it came from, when, and the words.
    struct Evidence: Identifiable, Hashable, Sendable {
        enum Kind: Hashable, Sendable {
            case yourWords, calendar, record

            /// The kind well's glyph. Paper 1GCZ-0 draws your words as the journal's page glyph (the tab bar's
            /// `text.page`); its calendar has no grid, which SF Symbols doesn't offer, so YO-4 draws it with the
            /// design system's `RCalendarGlyph` (REvidenceRow `.calendar`, YO-D29); `calendar` is the SF fallback.
            var symbol: String {
                switch self {
                case .yourWords: "text.page"
                case .calendar: "calendar"
                case .record: "doc.text"
                }
            }
        }

        let id: String
        let kind: Kind
        /// "12 oct · your words"
        let meta: String
        let words: String
    }

    /// A node of the map in its sheet.
    struct Node: Identifiable, Hashable, Sendable {
        let id: String
        let ref: NodeRef
        let confirmed: Bool
        let canConfirm: Bool
        /// "person"
        let kind: String
        /// "priya"
        let name: String
        /// What Retro believes (c:claim/stated) and how sure: "fairly sure · from 5 things · moved last week".
        let belief: String
        let meta: String
        let restsOn: [Evidence]
        let linked: [String]

        /// The same belief with the person's word on it: "still true" keeps it (`confirmed`).
        var confirming: Node {
            Node(
                id: id, ref: ref, confirmed: true, canConfirm: canConfirm, kind: kind, name: name, belief: belief, meta: meta,
                restsOn: restsOn, linked: linked
            )
        }

        /// The sheet's header, "person · priya".
        var header: String {
            "\(kind) · \(name)"
        }
    }

    /// Your answer to the sheet's pills.
    enum NodeAnswer: Hashable, Sendable {
        /// "still true"
        case stillTrue
        /// "not right": the belief is wrong (no words are sent from here).
        case notRight
    }
}
