//
//  RSpace.swift
//  F620 (founder, 3 Dec): spacing by relationship on the 2/4/8 scale (SPACING.md beside this file; the source of truth
//  is pipeline/SPACING.md). Six gap levels, the insets, and the levels that grow with Dynamic Type.
//
//  The rule: the gap between two things is larger than any gap inside either.
//  Gaps never use 16, 20 or 28: those are insets, and insets are not gaps.
//
import SwiftUI
import UIKit

/// The six gap levels, by relationship: what a gap sits between decides its level, never how it looks.
/// At the default text size each step is at least 1.5× the one below, so the levels read as different. Under larger
/// text the scaled levels close in (item reaches its 18 cap while group stays 24, 1.33×) but always stay in order.
/// Use one of these for every `spacing:` and every gap between siblings; use `RInset` for padding inside a container.
enum RSpace {
    /// 2. Lines of one tiny unit: a row's title and its second line ("daily brief" over "8:30 am" in the
    /// settings rows). Fixed. Optical only; never between two separate things.
    static let optical = RDimension.spaceLevelOptical

    /// 4. Parts of one element: an icon and its label, a bubble and its "sent". Grows with its text up to 6
    /// (`RScaledSpace.inside`). Never between two things that could stand alone.
    static let inside = RDimension.spaceLevelInside

    /// 8. Two things that belong together: a title and its subtitle, "today" and its rows, "join" and "cancel"
    /// on the waitlist sheet. Grows with its text up to 12 (`RScaledSpace.pair`).
    static let pair = RDimension.spaceLevelPair

    /// 12. Siblings in one group: goal card to goal card on Goals, row to row, chip to chip. Larger than any gap
    /// inside a sibling. Grows gently with the title up to 18 (`RScaledSpace.item`).
    static let item = RDimension.spaceLevelItem

    /// 24. One group and the next: a sheet's header and its field, the guess card and the goals under it, day to
    /// day in the drawer. Equals the page margin (`RInset.page`), so groups sit as far apart as from the screen's
    /// edge. Fixed.
    static let group = RDimension.spaceLevelGroup

    /// 40. Major parts of a page, and before a screen's or a sheet's main action: the waitlist note and "join",
    /// settings section to section, the account page's content and "sign out". Fixed.
    static let section = RDimension.spaceLevelSection

    /// The levels smallest first (tests).
    static let ladder: [CGFloat] = [optical, inside, pair, item, group, section]
}

/// Insets: the padding inside a container, from its edge to its content. An inset is never a gap between siblings,
/// and a gap never borrows an inset's value (16, 20 and 28 are insets only).
enum RInset {
    /// 12. Inside a row: from the row's edge to its title, as in a settings row.
    static let row = RDimension.insetRow

    /// 16. Inside a card: from the card's edge to its content, as in a goal card. Cards still stack closer (item 12)
    /// than their own padding: the card's edge already groups its content.
    static let card = RDimension.insetCard

    /// 20. Inside the one large card: the You answer card.
    static let cardLarge = RDimension.insetCardLarge

    /// 24. The page margin: left and right on every page (the 24 / 378 gutter). Equals `RSpace.group`.
    static let page = RDimension.insetPage

    /// 28. Inside a sheet: left and right of its content, as on the waitlist sheet.
    static let sheet = RDimension.insetSheet

    /// 24. Inside a dialog, on every side: the delete account dialog.
    static let dialog = RDimension.insetDialog
}

/// The levels that grow with Dynamic Type, each capped (6, 12, 18) so the ladder holds at every text size.
/// Inside and pair grow with `.body`, item with `.title`; optical, group and section stay fixed (layout space
/// doesn't grow, text-tied space does). Below the default text size they stay at their token: they only grow.
/// Pure functions of the size, the same scaling `@ScaledMetric(relativeTo:)` does, so tests reach every size.
extension RSpace {
    /// Cap for `inside`: 6.
    static let insideCap = RSpace.inside * 1.5
    /// Cap for `pair`: 12.
    static let pairCap = RSpace.pair * 1.5
    /// Cap for `item`: 18.
    static let itemCap = RSpace.item * 1.5

    /// `inside` at this text size: grows with `.body`, at most 6.
    static func inside(at size: DynamicTypeSize) -> CGFloat {
        Scaled.table[size]?.inside ?? inside
    }

    /// `pair` at this text size: grows with `.body`, at most 12.
    static func pair(at size: DynamicTypeSize) -> CGFloat {
        Scaled.table[size]?.pair ?? pair
    }

    /// `item` at this text size: grows with `.title`, at most 18.
    static func item(at size: DynamicTypeSize) -> CGFloat {
        Scaled.table[size]?.item ?? item
    }

    /// The six levels at this text size, smallest first (tests).
    static func ladder(at size: DynamicTypeSize) -> [CGFloat] {
        [optical, inside(at: size), pair(at: size), item(at: size), group, section]
    }

    /// The three scaled levels at one text size, worked out once for all twelve sizes on first use (a trait
    /// collection and font metrics per read would cost every `body` pass; A11).
    private struct Scaled {
        let inside: CGFloat
        let pair: CGFloat
        let item: CGFloat

        static let table: [DynamicTypeSize: Scaled] = Dictionary(uniqueKeysWithValues: DynamicTypeSize.allCases.map { size in
            let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(size))
            let body = UIFontMetrics(forTextStyle: .body), title = UIFontMetrics(forTextStyle: .title1)
            return (size, Scaled(
                inside: grown(RSpace.inside, by: body, traits, cap: insideCap),
                pair: grown(RSpace.pair, by: body, traits, cap: pairCap),
                item: grown(RSpace.item, by: title, traits, cap: itemCap)
            ))
        })

        /// `value` scaled the way iOS scales the style at these traits, never below `value`, never above `cap`.
        private static func grown(_ value: CGFloat, by metrics: UIFontMetrics, _ traits: UITraitCollection, cap: CGFloat) -> CGFloat {
            min(max(metrics.scaledValue(for: value, compatibleWith: traits), value), cap)
        }
    }
}

/// The scaled levels in a view, from the environment's text size: declare `private var space = RScaledSpace()`
/// and use `VStack(spacing: space.pair)` in `body`. Group and section don't scale: use `RSpace` for those.
struct RScaledSpace: DynamicProperty {
    @Environment(\.dynamicTypeSize) private var size

    /// `RSpace.inside`, grown with the text (max 6).
    var inside: CGFloat {
        RSpace.inside(at: size)
    }

    /// `RSpace.pair`, grown with the text (max 12).
    var pair: CGFloat {
        RSpace.pair(at: size)
    }

    /// `RSpace.item`, grown with the title (max 18).
    var item: CGFloat {
        RSpace.item(at: size)
    }
}
