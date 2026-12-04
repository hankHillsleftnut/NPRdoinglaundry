import QuartzCore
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
        // F374: 51 drawings and the dreaming feather
        #expect(RGlyph.allCases.count == 52)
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

    @Test("all 41 tracks load, 65 steps each, starting and ending where they say")
    func tracks() throws {
        #expect(RInkStore.trackNames.count == 41)
        for name in RInkStore.trackNames {
            let track = try #require(RInkStore.track(name))
            #expect(track.steps.count == 65, "\(name)")
            #expect(track.ms > 0 && track.ms <= 1500, "\(name)")
            #expect(!track.steps[0].prims.isEmpty || track.kind == .arrive, "\(name) starts empty")
            #expect(track.steps[0].prims.count % 12 == 0)
            if let from = track.from {
                #expect(RGlyph(rawValue: from) != nil || from == "wifi", "\(name) from \(from)")
            }
            if let to = track.to {
                #expect(RGlyph(rawValue: to) != nil, "\(name) to \(to)")
            }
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

    @Test("type-4 fillet sectors interpolate moving centres instead of treating them as polygon ranges")
    func filletCentresBlend() {
        let a = RInkStep(prims: [4, 0, 0, 0, 2, 3, 4, 1, 1, 0, 0, 1], edges: [], morph: 0, neck: 1)
        let b = RInkStep(prims: [4, 0, 0, 0, 6, 7, 4, 1, 1, 0, 0, 1], edges: [], morph: 0, neck: 1)
        let mid = RInkStep.blend(a, b, 0.5)
        #expect(mid.prims[4] == 4)
        #expect(mid.prims[5] == 5)
        let polygon = RInkStep(prims: [3, 0, 0, 0, 3, 0, 0, 0, 0, 0, 0, 0], edges: [], morph: 0, neck: 1)
        let changedRange = RInkStep(prims: [3, 0, 0, 0, 4, 0, 0, 0, 0, 0, 0, 0], edges: [], morph: 0, neck: 1)
        #expect(RInkStep.blend(polygon, changedRange, 0.25).prims == polygon.prims)
    }

    @Test("the actual listening data interpolates between baked samples on an ideal 120Hz schedule")
    func listeningSamplesInterpolate() throws {
        let track = try #require(RInkStore.motion("mic", .ambient))
        let samples = (0 ..< 180).map { track.step(at: Double($0) / 180) }
        let changes = zip(samples, samples.dropFirst()).filter { $0.prims != $1.prims || $0.edges != $1.edges }.count
        #expect(changes > 150, "65 baked samples must interpolate; this is data stepping, not a phone frame-rate measurement")
    }

    @Test("the requested listening loop starts after the mic change ends, and stops off screen")
    func pendingAmbientResumes() {
        // mic and mic-off are new drawings with no film between them yet (tools/ink/films/pack.mjs): the change is the
        // short cross-fade, and the listening loop is the mic's film
        #expect(RInkFilms.covers("mic") && RInkFilms.covers("mic-off"))
        #expect(RInkFilms.pair(from: "mic-off", to: "mic") == nil)
        let player = RInkPlayer()
        defer { player.stop() }
        player.appear(glyph: "mic-off", selected: false)
        player.change(from: "mic-off", to: "mic", reduceMotion: false)
        player.ambient("mic", on: true, reduceMotion: false, lowPower: false)
        #expect(player.fade?.to == "mic", "the change runs first; the loop waits behind it")
        #expect(player.film == nil)
        #expect(player.tick(CACurrentMediaTime() + 100), "a resumed loop keeps its clock registration")
        #expect(player.film?.film.kind == .ambient)
        player.stop()
        #expect(!player.tick(CACurrentMediaTime() + 100))
        player.settings(reduceMotion: false, lowPower: false)
        #expect(player.film == nil && player.frame == nil, "off-screen stop clears the pending ambient request")
    }

    @Test("a pending listening request switched off during the change never starts a loop")
    func cancelledAmbientDoesNotResume() {
        let player = RInkPlayer()
        defer { player.stop() }
        player.appear(glyph: "mic-off", selected: false)
        player.change(from: "mic-off", to: "mic", reduceMotion: false)
        player.ambient("mic", on: true, reduceMotion: false, lowPower: false)
        player.ambient("mic", on: false, reduceMotion: false, lowPower: false)
        #expect(!player.tick(CACurrentMediaTime() + 100))
        #expect(player.film == nil && player.frame == nil)
    }

    @Test("live Reduce Motion and Low Power stop the listening film and resume only when permitted")
    func liveMotionPolicy() {
        let player = RInkPlayer()
        defer { player.stop() }
        player.appear(glyph: "mic", selected: false)
        player.ambient("mic", on: true, reduceMotion: false, lowPower: false)
        #expect(player.film?.film.kind == .ambient)
        player.settings(reduceMotion: true, lowPower: false)
        #expect(player.film == nil)
        #expect(!player.tick(CACurrentMediaTime() + 100))
        player.settings(reduceMotion: false, lowPower: true)
        #expect(player.film == nil)
        player.settings(reduceMotion: false, lowPower: false)
        #expect(player.film?.film.kind == .ambient)
        player.settings(reduceMotion: false, lowPower: true)
        #expect(player.film == nil)
        #expect(!player.tick(CACurrentMediaTime() + 100))
    }

    @Test("enabling Reduce Motion during a glyph pair replaces its film with the short still cross-fade")
    func reduceMotionInterruptsPair() {
        let player = RInkPlayer()
        defer { player.stop() }
        player.appear(glyph: "play", selected: false)
        player.change(from: "play", to: "pause", reduceMotion: false)
        #expect(player.film?.film.kind == .pair)
        player.settings(reduceMotion: true, lowPower: false)
        #expect(player.film == nil)
        #expect(player.fade?.from == "play")
        #expect(player.fade?.to == "pause")
        #expect(!player.tick(CACurrentMediaTime() + 100))
        #expect(player.rest == "pause")
    }

    @Test("a second tap mid-turn restarts the act; a pair or a fade in flight is left alone")
    func actRestartsMidTurn() throws {
        let film = try #require(RInkFilms.motion("skip-back-15", .act))
        let player = RInkPlayer()
        defer { player.stop() }
        player.appear(glyph: "skip-back-15", selected: false)
        player.act("skip-back-15", reduceMotion: false)
        #expect(player.film?.progress == 0)
        #expect(player.tick(CACurrentMediaTime() + film.ms / 2000))
        #expect((player.film?.progress ?? 0) > 0.25, "the first turn is under way")
        player.act("skip-back-15", reduceMotion: false)
        #expect(player.film?.film.name == film.name)
        #expect(player.film?.progress == 0, "the second tap starts the turn again")

        let pair = RInkPlayer()
        defer { pair.stop() }
        pair.appear(glyph: "play", selected: false)
        pair.change(from: "play", to: "pause", reduceMotion: false)
        pair.act("skip-back-15", reduceMotion: false)
        #expect(pair.film?.film.kind == .pair)

        let fade = RInkPlayer()
        defer { fade.stop() }
        fade.appear(glyph: "mic-off", selected: false)
        fade.change(from: "mic-off", to: "send", reduceMotion: false)
        fade.act("skip-back-15", reduceMotion: false)
        #expect(fade.film == nil)
        #expect(fade.fade?.to == "send")
    }

    @Test("a fresh contact on an already-selected tab replays selection without changing its weight")
    func selectedTabReplays() {
        let player = RInkPlayer()
        defer { player.stop() }
        player.appear(glyph: "journal", selected: true)
        player.select("journal", selected: true, reduceMotion: false, replay: true)
        #expect(player.film?.film.kind == .select)
        #expect(player.film?.weight == 1, "already selected: the stroke stays at the selected weight")
        #expect(!player.tick(CACurrentMediaTime() + 100))
        #expect(player.restSelected == true)
        player.select("journal", selected: true, reduceMotion: false, replay: true)
        #expect(player.film?.film.kind == .select)
    }

    @Test("F631: only a finger on a tab the user is not on plays its select; the current tab's icon stays still")
    func selectContact() {
        let contact = RTabTouch.contact(.goals, current: nil)
        #expect(RTabBar.selectContact(contact, on: .goals, selection: .journal) == AnyHashable(contact.id))
        #expect(RTabBar.selectContact(contact, on: .goals, selection: .goals) == nil, "a touch on the current tab")
        #expect(RTabBar.selectContact(contact, on: .you, selection: .journal) == nil, "another tab's contact")
        #expect(RTabBar.selectContact(nil, on: .goals, selection: .journal) == nil, "no finger: a swipe, a deep link")
    }

    @Test("one contact has one trigger, and GestureState cancellation permits a fresh same-tab trigger")
    func contactCancellation() {
        var contact: RTabTouch? = RTabTouch.contact(.journal, current: nil)
        let first = contact
        contact = RTabTouch.contact(.journal, current: contact)
        #expect(contact == first, "movement within the touch does not retrigger selection")
        var press = RTabPress()
        if let contact {
            press.began(contact)
        }
        // GestureState restores its nil initial value on cancellation as well as normal end.
        contact = nil
        if let first {
            press.ended(first.id, current: contact)
        }
        #expect(press.held == nil, "cancellation releases the temporary selected picture")
        contact = RTabTouch.contact(.journal, current: contact)
        #expect(contact?.tab == .journal)
        #expect(contact?.id != first?.id, "the next selected-tab contact gets its own motion")
        if let contact {
            press.began(contact)
        }
        if let first {
            press.ended(first.id, current: nil)
        }
        #expect(press.held == contact, "an old deferred cleanup cannot clear the new touch")
        if let contact {
            press.ended(contact.id, current: contact)
        }
        #expect(press.held == contact, "a contact still down keeps its picture")
    }

    @Test("the ink override is honored only by Debug and TestFlight, never App Store Release")
    func overrideIsolation() {
        for forced in [nil, false, true] as [Bool?] {
            #expect(!DesignV2.inkIconsEnabled(debug: false, testFlight: false, override: forced))
        }
        #expect(DesignV2.inkIconsEnabled(debug: true, testFlight: false, override: nil))
        #expect(DesignV2.inkIconsEnabled(debug: false, testFlight: true, override: nil))
        #expect(!DesignV2.inkIconsEnabled(debug: true, testFlight: false, override: false))
        #expect(!DesignV2.inkIconsEnabled(debug: false, testFlight: true, override: false))
    }
}
