@testable import Retrospect
import SwiftUI
import Testing

/// The ink icons (F133, F148, PLAN.md §3): the baked data loads, every drawing the name table points at
/// exists, the pairs the app changes between have tracks, and the stroke follows the size rule.
@MainActor
struct RInkTests {
    /// Every SF name a live or staged screen hands to RSymbol (INVENTORY.md §1, §2, §5A).
    static let liveSymbols = [
        "play.fill", "pause.fill", "arrow.clockwise", "square.and.arrow.up", "chevron.down", "chevron.right", "chevron.left",
        "xmark", "checkmark", "mic", "mic.slash", "arrow.up", "magnifyingglass", "plus", "slider.horizontal.3", "text.bubble",
        "wifi.slash", "exclamationmark.circle", "arrow.up.right", "sidebar.left", "rectangle.portrait.and.arrow.right",
        "text.page", "dot.radiowaves.left.and.right", "target", "point.3.connected.trianglepath.dotted", "sun.horizon",
        "list.bullet", "arrow.down.circle", "calendar", "heart", "doc.text", "doc.on.doc", "envelope", "circle.grid.2x2",
        "music.note", "play.rectangle", "link", "hand.thumbsup", "hand.thumbsdown", "paperplane",
        "iphone.radiowaves.left.and.right", "tray",
        // staged
        "keyboard", "chevron.up.chevron.down", "arrow.down.to.line", "lock", "sparkles",
    ]

    @Test("every SF name a screen uses maps to an ink drawing, and every drawing has a still")
    func table() {
        for symbol in Self.liveSymbols {
            #expect(RGlyph(symbol: symbol) != nil, "no ink drawing for \(symbol)")
        }
        for glyph in RGlyph.allCases {
            #expect(RInkStore.still(glyph.rawValue) != nil, "no still for \(glyph.rawValue)")
        }
        #expect(Set(RInkStore.icons) == Set(RGlyph.allCases.map(\.rawValue)))
    }

    @Test("the tab symbols are ink drawings")
    func tabs() {
        for tab in RTab.allCases {
            let glyph = RGlyph(symbol: tab.symbol)
            #expect(glyph?.rawValue == tab.rawValue)
            #expect(RInkStore.motion(tab.rawValue, .select) != nil, "\(tab) has no select")
            #expect(RInkStore.deselect(tab.rawValue) != nil, "\(tab) has no deselect")
            // F166: a tab's motion finishes under 450 ms
            #expect((RInkStore.motion(tab.rawValue, .select)?.ms ?? 1000) < 450)
        }
    }

    @Test("all 40 tracks load, 65 steps each, starting and ending where they say")
    func tracks() throws {
        #expect(RInkStore.trackNames.count == 40)
        for name in RInkStore.trackNames {
            let track = try #require(RInkStore.track(name))
            #expect(track.steps.count == 65, "\(name)")
            #expect(track.ms > 0 && track.ms <= 1500, "\(name)")
            #expect(!track.steps[0].prims.isEmpty || track.kind == .arrive, "\(name) starts empty")
            #expect(track.steps[0].prims.count % 12 == 0)
            if let from = track.from { #expect(RGlyph(rawValue: from) != nil || from == "wifi", "\(name) from \(from)") }
            if let to = track.to { #expect(RGlyph(rawValue: to) != nil, "\(name) to \(to)") }
        }
    }

    @Test("the app's glyph changes have tracks, both ways")
    func pairs() throws {
        let playPause = try #require(RInkStore.pair(from: "play", to: "pause"))
        #expect(playPause.forward)
        let pausePlay = try #require(RInkStore.pair(from: "pause", to: "play"))
        #expect(!pausePlay.forward && pausePlay.track.name == playPause.track.name)
        #expect(RInkStore.pair(from: "mic", to: "mic-off")?.forward == true)
        #expect(RInkStore.pair(from: "mic-off", to: "mic")?.forward == false)
        #expect(RInkStore.pair(from: "mic", to: "send") != nil)
        #expect(RInkStore.pair(from: "send", to: "check") != nil)
        #expect(RInkStore.pair(from: "play", to: "retry") != nil)
        #expect(RInkStore.pair(from: "pause", to: "retry") != nil)
        // retry back to play plays the gather backwards
        #expect(RInkStore.pair(from: "retry", to: "play")?.forward == false)
        // no track: a cross-fade
        #expect(RInkStore.pair(from: "mic-off", to: "send") == nil)
    }

    @Test("a step between two others blends when the shapes match")
    func blend() throws {
        let track = try #require(RInkStore.track("skip-back-15/act"))
        let first = track.step(at: 0)
        #expect(first.prims == track.steps[0].prims)
        let last = track.step(at: 1)
        #expect(last.prims == track.steps[64].prims)
        let mid = track.step(at: 0.5 / 64)
        #expect(mid.prims.count == track.steps[0].prims.count)
    }

    @Test("stroke by size: 1.5 at 16 and below, 1.75 at 24, 2.0 selected, Bold Text adds 0.25")
    func stroke() {
        #expect(RIconWeight.regular.points(at: 14, boldText: false) == 1.5)
        #expect(RIconWeight.regular.points(at: 16, boldText: false) == 1.5)
        #expect(RIconWeight.regular.points(at: 22, boldText: false) == 1.6875)
        #expect(RIconWeight.regular.points(at: 24, boldText: false) == 1.75)
        #expect(RIconWeight.regular.points(at: 30, boldText: false) == 1.75)
        #expect(RIconWeight.selected.points(at: 22, boldText: false) == 2.0)
        #expect(RIconWeight.selected.points(at: 22, boldText: true) == 2.25)
        #expect(RIconWeight(.semibold) == .semibold)
    }

    @Test("D3: the composer's ink mic shows its state; the SF one showed the action")
    func micState() {
        #expect(RVoiceComposer.micSymbol(mode: .listening, ink: true) == "mic")
        #expect(RVoiceComposer.micSymbol(mode: .muted, ink: true) == "mic.slash")
        #expect(RVoiceComposer.micSymbol(mode: .listening, ink: false) == "mic.slash")
        #expect(RVoiceComposer.micSymbol(mode: .muted, ink: false) == "mic")
    }

    @Test("an icon at rest renders as a path, the same in light and dark shape")
    func restRenders() throws {
        for scheme in [ColorScheme.light, .dark] {
            let view = RIcon(.journal, size: RDimension.sizeTabIcon).environment(\.colorScheme, scheme)
            let image = try #require(ImageRenderer(content: view).uiImage)
            #expect(image.size.width == RDimension.sizeTabIcon)
        }
    }
}
