import QuartzCore
@testable import Retrospect
import SwiftUI
import Testing

/// The founder's approved ink films (#422): the packed file loads whole, a damaged one never traps or hangs, a film
/// played slower than it was filmed blends between its frames, and the tabs select and settle on one tempo.
@MainActor
struct RInkFilmsTests {
    @Test("the packed file holds 38 stills and 22 films, each sampled at 120 fps over its length")
    func catalogue() throws {
        #expect(RInkFilms.stillNames.count == 38)
        #expect(RInkFilms.filmNames.count == 22)
        for name in RInkFilms.stillNames {
            #expect(RGlyph(rawValue: name) != nil, "the still \(name) is no glyph")
        }
        for name in RInkFilms.filmNames {
            let parts = name.split(separator: "/").map(String.init)
            let film = try #require(
                parts.count == 2 && parts[1] != "pause" && parts[1] != "play"
                    ? RInkFilms.motion(parts[0], Self.kind(parts[1]))
                    : RInkFilms.pair(from: parts[0], to: parts[1]),
                "\(name)"
            )
            #expect(film.frames.count == Int((film.ms / 1000 * 120).rounded()) + 1, "\(name)")
            #expect(RInkFilms.covers(film.icon), "\(name) moves a glyph with no new still")
            #expect(RInkFilms.opening(film.icon, film.kind)?.ops.count == film.frames[0].ops.count, "\(name)")
        }
        for tab in RTab.allCases {
            #expect(RInkFilms.motion(tab.rawValue, .select) != nil, "\(tab) has no select film")
        }
    }

    @Test("between two filmed frames of the same shapes the drawing blends; otherwise it is the nearer frame")
    func blending() throws {
        let film = try #require(RInkFilms.motion("journal", .select))
        let pairs = zip(film.frames, film.frames.dropFirst()).enumerated()
        // two neighbours that differ and are the same shapes
        let (index, (first, second)) = try #require(pairs.first { pair in
            let (frame, next) = pair.element
            return frame.ops.map(\.path.description) != next.ops.map(\.path.description) && frame.blended(to: next, amount: 0.5) != nil
        })
        #expect(first.blended(to: second, amount: 0)?.ops.map(\.path.description) == first.ops.map(\.path.description))
        #expect(first.blended(to: second, amount: 1)?.ops.map(\.path.description) == second.ops.map(\.path.description))
        let step = 1 / Double(film.frames.count - 1)
        let middle = film.drawing(at: (Double(index) + 0.5) * step).ops.map(\.path.description)
        #expect(middle != first.ops.map(\.path.description) && middle != second.ops.map(\.path.description), "a frame between two filmed frames")
        #expect(film.drawing(at: Double(index) * step).ops.map(\.path.description) == first.ops.map(\.path.description))

        let one = RInkFilmFrame(clips: [], ops: [Self.line(to: 1)])
        let two = RInkFilmFrame(clips: [], ops: [Self.line(to: 1), Self.line(to: 2)])
        #expect(one.blended(to: two, amount: 0.5) == nil, "a stroke that appears does not blend")
        let mixed = RInkFilm(name: "test", icon: "test", from: nil, to: nil, kind: .act, ms: 100, frames: [one, two])
        #expect(mixed.drawing(at: 0.4).ops.count == 1 && mixed.drawing(at: 0.6).ops.count == 2, "the nearer frame")
    }

    @Test("a damaged file never traps, reads past a path, or loops on a huge count")
    func damagedFile() {
        // a cubic whose operands run past its path, after a good move
        var truncated = Bytes()
        truncated.frame(paths: [[0, 1, 1, 2, 3, 4]])
        var reader = RInkFilmReader(truncated.data)
        let frame = reader.frame()
        #expect(frame.ops.count == 1)
        #expect(frame.ops[0].path.description == Self.line(to: nil).path.description)

        // a command that is not a number
        var nan = Bytes()
        nan.frame(paths: [[.nan, 1, 1]])
        reader = RInkFilmReader(nan.data)
        #expect(reader.frame().ops.first?.path.isEmpty == true)

        // a count no file this size could hold
        var huge = Bytes()
        huge.u16(0)
        huge.u16(UInt16.max)
        reader = RInkFilmReader(huge.data)
        #expect(reader.frame().ops.isEmpty)
        #expect(reader.broken)

        // a header and nothing after it, and a file of noise
        var header = Bytes()
        header.raw(Array("INKF".utf8))
        header.u32(1)
        header.u32(UInt32.max)
        #expect(RInkFilms.readCatalog(header.data) == nil)
        #expect(RInkFilms.readCatalog(Data((0 ..< 64).map { UInt8(truncatingIfNeeded: $0 &* 37) })) == nil)
        #expect(RInkFilms.readFilms(header.data, at: 8).isEmpty)
    }

    @Test("every tab selects over one tempo, its stroke growing from where it was to the selected weight")
    func oneTempo() {
        for tab in RTab.allCases {
            let player = RInkPlayer()
            defer { player.stop() }
            player.appear(glyph: tab.rawValue, selected: false)
            player.select(tab.rawValue, selected: true, reduceMotion: false)
            #expect(player.film?.film.kind == .select)
            #expect(player.film?.weight == 0, "\(tab) starts at the weight it had, no step on the first frame")
            #expect(player.tick(CACurrentMediaTime() + RNumber.motionDurationTabSelect / 2))
            let half = player.film?.progress ?? 0
            #expect(abs(half - 0.5) < 0.05, "\(tab) is half way at half the tempo (\(half))")
            #expect(abs((player.film?.weight ?? 0) - half) < 0.001, "the stroke grows with the film")
            #expect(!player.tick(CACurrentMediaTime() + RNumber.motionDurationTabSelect + 0.05))
            #expect(player.restSelected == true)
        }
    }

    @Test("F631: the tab selects are filmed at the select tempo, and podcasts, goals and you open and close on the same still")
    func calmSelects() throws {
        for tab in RTab.allCases {
            let film = try #require(RInkFilms.motion(tab.rawValue, .select))
            #expect(film.ms / 1000 == RNumber.motionDurationTabSelect, "\(tab) is filmed at the tempo it plays at: no frame repeats")
            guard tab != .journal else { continue }
            let first = try #require(film.frames.first).ops.map(\.path.description)
            let last = try #require(film.frames.last).ops.map(\.path.description)
            #expect(first == last, "\(tab) never leaves the bar: its select starts on the still it ends on")
            let still = try #require(RInkFilms.still(tab.rawValue)).ops.map(\.path.description)
            #expect(first == still, "\(tab)'s select starts on the drawing the bar shows at rest: touch-down never pops")
        }
    }

    @Test("F631: a selection with no finger on the icon plays nothing, the stroke only eases to the selected weight")
    func quietSelect() throws {
        let player = RInkPlayer()
        defer { player.stop() }
        player.appear(glyph: "goals", selected: false)
        player.select("goals", selected: true, reduceMotion: false, quiet: true)
        #expect(player.film == nil, "a swipe between pages plays no film")
        let fade = try #require(player.fade)
        #expect(fade.from == fade.to && fade.held == nil && fade.weight == 0, "the same drawing, its stroke starting where it was")
        #expect(!player.tick(CACurrentMediaTime() + RNumber.motionDurationFast + 0.05))
        #expect(player.restSelected == true)
        // leaving it is the same short settle as ever
        player.select("goals", selected: false, reduceMotion: false, quiet: true)
        #expect(player.film == nil && player.fade != nil)
    }

    @Test("leaving a tab mid-select fades from the frame it reached to the still over a short ease, never in one frame")
    func deselectSettles() throws {
        let player = RInkPlayer()
        defer { player.stop() }
        player.appear(glyph: "goals", selected: false)
        player.select("goals", selected: true, reduceMotion: false)
        #expect(player.tick(CACurrentMediaTime() + RNumber.motionDurationTabSelect / 2))
        let reached = try #require(player.film)
        player.select("goals", selected: false, reduceMotion: false)
        let fade = try #require(player.fade, "the deselect is a short settle, not an instant swap")
        #expect(fade.held?.ops.map(\.path.description) == reached.film.drawing(at: reached.progress).ops.map(\.path.description))
        #expect(fade.weight == reached.weight, "the stroke starts from where it was")
        #expect(player.tick(CACurrentMediaTime() + RNumber.motionDurationFast / 2), "still settling")
        #expect((player.fade?.weight ?? 1) < reached.weight)
        #expect(!player.tick(CACurrentMediaTime() + RNumber.motionDurationFast + 0.05))
        #expect(player.restSelected == false)

        // a tab at rest eases its stroke back too, and Reduce Motion selects with the same short settle
        let resting = RInkPlayer()
        defer { resting.stop() }
        resting.appear(glyph: "you", selected: true)
        resting.select("you", selected: false, reduceMotion: false)
        #expect(resting.fade?.weight == 1 && resting.fade?.held == nil)
        #expect(resting.tick(CACurrentMediaTime() + RNumber.motionDurationFast / 2))
        resting.select("you", selected: true, reduceMotion: true)
        #expect(resting.film == nil && resting.fade != nil)
    }

    // MARK: helpers

    private static func kind(_ name: String) -> RInkTrack.Kind {
        switch name {
        case "arrive": .arrive
        case "ambient": .ambient
        case "select": .select
        default: .act
        }
    }

    /// A stroke from (1, 1) to (`to`, 1), or a lone move to (1, 1).
    private static func line(to end: CGFloat?) -> RInkFilmFrame.Operation {
        var path = Path()
        path.move(to: CGPoint(x: 1, y: 1))
        if let end {
            path.addLine(to: CGPoint(x: end, y: 1))
        }
        return RInkFilmFrame.Operation(paint: .stroke(RInkMetrics.drawnStroke), clip: -1, path: path)
    }
}

/// Little-endian bytes in RInkFilms.bin's layout.
private struct Bytes {
    var data = Data()

    mutating func raw(_ bytes: [UInt8]) {
        data.append(contentsOf: bytes)
    }

    mutating func u16(_ value: UInt16) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    mutating func u32(_ value: UInt32) {
        withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
    }

    mutating func f32(_ value: Float) {
        u32(value.bitPattern)
    }

    /// A frame of no clips and one stroke per path.
    mutating func frame(paths: [[Float]]) {
        u16(0)
        u16(UInt16(paths.count))
        for floats in paths {
            raw([2, 0])
            u16(UInt16(bitPattern: -1))
            f32(Float(RInkMetrics.drawnStroke))
            u32(UInt32(floats.count))
            floats.forEach { f32($0) }
        }
    }
}
