//
//  RSpaceTests.swift
//  F620 (founder, 3 Dec): the spacing levels. The ladder holds at every Dynamic Type size (optical < inside < pair
//  < item < group < section), the scaled levels stay within their caps, and the insets keep their values.
//
@testable import Retrospect
import SwiftUI
import Testing

struct RSpaceTests {
    @Test("the six levels and the insets keep their values")
    func values() {
        #expect(RSpace.ladder == [2, 4, 8, 12, 24, 40])
        #expect([RInset.row, RInset.card, RInset.cardLarge, RInset.page, RInset.sheet, RInset.dialog] == [12, 16, 20, 24, 28, 24])
        #expect(RSpace.group == RInset.page, "groups sit as far apart as from the screen's edge")
    }

    @Test("gaps never borrow an inset-only value (16, 20, 28)")
    func gapsAreNotInsets() {
        for inset in [RInset.card, RInset.cardLarge, RInset.sheet] {
            #expect(!RSpace.ladder.contains(inset))
        }
    }

    @Test("at the default text size each level is at least 1.5× the one below; optical to inside is 2×")
    func ratios() {
        let levels = RSpace.ladder(at: .large)
        #expect(levels[1] / levels[0] == 2)
        for (lower, upper) in zip(levels, levels.dropFirst()) {
            #expect(upper / lower >= 1.5, "\(levels)")
        }
    }

    @Test("the ladder holds at every Dynamic Type size", arguments: DynamicTypeSize.allCases)
    func ladder(size: DynamicTypeSize) {
        let levels = RSpace.ladder(at: size)
        for (lower, upper) in zip(levels, levels.dropFirst()) {
            #expect(lower < upper, "\(size): \(levels)")
        }
    }

    @Test("the scaled levels never shrink below their token and never pass their caps", arguments: DynamicTypeSize.allCases)
    func caps(size: DynamicTypeSize) {
        let inside = RSpace.inside(at: size), pair = RSpace.pair(at: size), item = RSpace.item(at: size)
        #expect(inside >= RSpace.inside && inside <= 6)
        #expect(pair >= RSpace.pair && pair <= 12)
        #expect(item >= RSpace.item && item <= 18)
    }

    @Test("the default text size draws the tokens; the largest size reaches the caps")
    func ends() {
        #expect(RSpace.ladder(at: .large) == RSpace.ladder)
        #expect(RSpace.inside(at: .accessibility5) == RSpace.insideCap)
        #expect(RSpace.pair(at: .accessibility5) == RSpace.pairCap)
        #expect(RSpace.item(at: .accessibility5) == RSpace.itemCap)
    }

    @Test("all 12 Dynamic Type sizes are walked")
    func sizes() {
        #expect(DynamicTypeSize.allCases.count == 12)
    }
}
