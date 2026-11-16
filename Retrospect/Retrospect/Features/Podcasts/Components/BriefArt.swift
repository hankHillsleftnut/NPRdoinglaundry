//
//  BriefArt.swift
//  P.brief-art (change 15, F104: "every brief has the same blue art"): each brief wears its own mesh,
//  made on the phone from its topic and its date, with no image model. Topic and date pick one of the
//  design system's artwork palettes (gradient.mesh*: brief, morning, evening, first) and move that
//  palette's points a little, so every day looks its own and every brief still
//  belongs to the family. The same brief always gets the same art (a stable FNV-1a seed, never Swift's
//  per-launch hash). The palettes keep their bases and colours: only the points move, inside the panel.
//
import SwiftUI

struct BriefArt: Equatable, Hashable {
    /// One of the artwork palettes from the tokens.
    enum Palette: CaseIterable, Hashable {
        case brief, morning, evening, first

        var recipe: RArtworkRecipe {
            switch self {
            case .brief: RArtworkRecipes.brief
            case .morning: RArtworkRecipes.morning
            case .evening: RArtworkRecipes.evening
            case .first: RArtworkRecipes.first
            }
        }
    }

    let palette: Palette
    /// Where the points move, from topic and date.
    let seed: UInt64

    init(topic: String, date: String) {
        seed = Self.seed("\(date)|\(topic.lowercased())")
        // topic and date both pick the palette: a run of briefs on the same topic still changes day to day
        palette = Palette.allCases[Int(seed % UInt64(Palette.allCases.count))]
    }

    /// The palette's recipe with its points moved by the seed: each point up to `reach` of the panel in
    /// x and y, its reach scaled by up to `spread` either way. Nothing leaves the panel.
    var recipe: RArtworkRecipe {
        let base = palette.recipe
        var bits = seed
        let blobs = base.blobs.map { blob in
            let dx = Self.unit(&bits) * Self.reach
            let dy = Self.unit(&bits) * Self.reach
            let grow = 1 + Self.unit(&bits) * Self.spread
            return RArtworkRecipe.Blob(
                color: blob.color,
                x: min(max(blob.x + dx, 0), 1),
                y: min(max(blob.y + dy, 0), 1),
                radius: blob.radius * grow,
                weight: blob.weight
            )
        }
        return RArtworkRecipe(base: base.base, blobs: blobs, softness: base.softness, grain: base.grain)
    }

    /// How far a point may move, as a share of the panel, and how much its reach may change.
    private static let reach = 0.18
    private static let spread = 0.15

    /// FNV-1a, 64 bit: stable across launches and devices.
    static func seed(_ text: String) -> UInt64 {
        var hash: UInt64 = 0xCBF2_9CE4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01B3
        }
        return hash
    }

    /// The next value in −1…1 from a SplitMix64 step on `bits`.
    private static func unit(_ bits: inout UInt64) -> Double {
        bits &+= 0x9E37_79B9_7F4A_7C15
        var z = bits
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        z ^= z >> 31
        return Double(z >> 11) / Double(UInt64(1) << 53) * 2 - 1
    }
}
