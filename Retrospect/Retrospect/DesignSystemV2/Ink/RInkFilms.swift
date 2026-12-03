//
//  RInkFilms.swift
//  The founder's approved ink icons (19 Nov, the Ink Cover Flow defaults): every new still drawing and every motion
//  film, exactly as filmed. Each film is the approved module played at app speed (its springs scale with the clock),
//  sampled at 120 fps and packed by tools/ink/films/pack.mjs into RInkFilms.bin (the format is written there).
//  A frame is a short display list (fill, even-odd fill, round-capped stroke, each optionally clipped), so the app
//  draws the same geometry the films were made from: no second copy of any motion, no shader.
//
//  Where a glyph has a drawing here it replaces the older engine's still and tracks (RInkStore): a change with no
//  film here cross-fades rather than play an old track that ends on the old drawing.
//
//  Two loads, so a first render never builds a film: the catalogue (the stills and each film's first frame) is all a
//  resting icon reads; the films themselves open only when something moves, and both are opened off the main thread
//  at launch (`prewarm`).
//
import Foundation
import SwiftUI

/// One frame of a film: clip shapes and the operations that paint the ink.
struct RInkFilmFrame {
    enum Paint {
        case fill, evenOdd, stroke(CGFloat)
    }

    struct Operation {
        let paint: Paint
        let clip: Int
        let path: Path
    }

    let clips: [Path]
    let ops: [Operation]

    /// Draws the frame on the 24 grid scaled to `size`. `stroke` is the stroke this size and weight want, in grid
    /// units; the frame was drawn at 1.75, so strokes scale by it and fills grow by the same edge (as the stills did).
    func draw(in context: inout GraphicsContext, size: CGFloat, stroke: CGFloat, tint: Color) {
        let scale = size / RInkMetrics.grid
        context.scaleBy(x: scale, y: scale)
        let ratio = stroke / RInkMetrics.drawnStroke
        let grow = stroke - RInkMetrics.drawnStroke
        let shading = GraphicsContext.Shading.color(tint)
        for op in ops {
            if op.clip >= 0, op.clip < clips.count {
                // a clipped copy of the context, not a layer: no offscreen pass per operation per frame
                var clipped = context
                clipped.clip(to: clips[op.clip])
                Self.paint(op, in: &clipped, shading: shading, ratio: ratio, grow: grow)
            } else {
                Self.paint(op, in: &context, shading: shading, ratio: ratio, grow: grow)
            }
        }
    }

    private static func paint(_ op: Operation, in context: inout GraphicsContext, shading: GraphicsContext.Shading, ratio: CGFloat, grow: CGFloat) {
        switch op.paint {
        case .fill:
            fill(op.path, evenOdd: false, in: &context, shading: shading, grow: grow)
        case .evenOdd:
            fill(op.path, evenOdd: true, in: &context, shading: shading, grow: grow)
        case let .stroke(width):
            context.stroke(op.path, with: shading, style: StrokeStyle(lineWidth: width * ratio, lineCap: .round, lineJoin: .round))
        }
    }

    private static func fill(_ path: Path, evenOdd: Bool, in context: inout GraphicsContext, shading: GraphicsContext.Shading, grow: CGFloat) {
        context.fill(path, with: shading, style: FillStyle(eoFill: evenOdd))
        if grow > 0.01 {
            context.stroke(path, with: shading, style: StrokeStyle(lineWidth: grow, lineCap: .round, lineJoin: .round))
        }
    }

    /// This frame moved toward `next` by `amount` (0 to 1), or nil when the two are not the same shapes (a stroke
    /// that appears, a path that gains a segment): then the nearer frame is the honest answer.
    func blended(to next: RInkFilmFrame, amount: CGFloat) -> RInkFilmFrame? {
        guard clips.count == next.clips.count, ops.count == next.ops.count else { return nil }
        var blendedClips: [Path] = []
        blendedClips.reserveCapacity(clips.count)
        for (clip, nextClip) in zip(clips, next.clips) {
            guard let path = clip.blended(to: nextClip, amount: amount) else { return nil }
            blendedClips.append(path)
        }
        var blendedOps: [Operation] = []
        blendedOps.reserveCapacity(ops.count)
        for (op, nextOp) in zip(ops, next.ops) {
            guard op.clip == nextOp.clip,
                  let paint = op.paint.blended(to: nextOp.paint, amount: amount),
                  let path = op.path.blended(to: nextOp.path, amount: amount)
            else {
                return nil
            }
            blendedOps.append(Operation(paint: paint, clip: op.clip, path: path))
        }
        return RInkFilmFrame(clips: blendedClips, ops: blendedOps)
    }
}

extension RInkFilmFrame.Paint {
    func blended(to next: Self, amount: CGFloat) -> Self? {
        switch (self, next) {
        case (.fill, .fill):
            .fill
        case (.evenOdd, .evenOdd):
            .evenOdd
        case let (.stroke(width), .stroke(nextWidth)):
            .stroke(width + (nextWidth - width) * amount)
        default:
            nil
        }
    }
}

extension Path {
    /// Every point moved toward the same point of `next` by `amount`, or nil when the two paths are not the same
    /// commands in the same order.
    func blended(to next: Path, amount: CGFloat) -> Path? {
        var elements: [Path.Element] = []
        forEach { elements.append($0) }
        var nextElements: [Path.Element] = []
        next.forEach { nextElements.append($0) }
        guard elements.count == nextElements.count else { return nil }
        func mix(_ point: CGPoint, _ nextPoint: CGPoint) -> CGPoint {
            CGPoint(x: point.x + (nextPoint.x - point.x) * amount, y: point.y + (nextPoint.y - point.y) * amount)
        }
        var out = Path()
        for (element, nextElement) in zip(elements, nextElements) {
            switch (element, nextElement) {
            case let (.move(point), .move(nextPoint)):
                out.move(to: mix(point, nextPoint))
            case let (.line(point), .line(nextPoint)):
                out.addLine(to: mix(point, nextPoint))
            case let (.quadCurve(point, control), .quadCurve(nextPoint, nextControl)):
                out.addQuadCurve(to: mix(point, nextPoint), control: mix(control, nextControl))
            case let (.curve(point, control1, control2), .curve(nextPoint, nextControl1, nextControl2)):
                out.addCurve(to: mix(point, nextPoint), control1: mix(control1, nextControl1), control2: mix(control2, nextControl2))
            case (.closeSubpath, .closeSubpath):
                out.closeSubpath()
            default:
                return nil
            }
        }
        return out
    }
}

/// One motion of one icon, as filmed: `pair` changes `from` into `to`; `act`, `arrive`, `select` and `ambient`
/// belong to `icon`. Played straight over `ms` (the film carries its own springs).
struct RInkFilm {
    let name: String
    let icon: String
    let from: String?
    let to: String?
    let kind: RInkTrack.Kind
    let ms: Double
    /// Never empty (the loader drops a film without frames).
    let frames: [RInkFilmFrame]

    /// The frame at a progress from 0 to 1. Between two of the 120 fps frames it blends them when they are the same
    /// shapes, so a film played longer than it was filmed still moves on every display frame; otherwise the nearest.
    func drawing(at progress: Double) -> RInkFilmFrame {
        let position = min(max(progress, 0), 1) * Double(frames.count - 1)
        let lower = Int(position.rounded(.down))
        let amount = position - Double(lower)
        guard lower + 1 < frames.count, amount > Self.onFrame else { return frames[lower] }
        guard amount < 1 - Self.onFrame else { return frames[lower + 1] }
        return frames[lower].blended(to: frames[lower + 1], amount: CGFloat(amount)) ?? frames[amount < 0.5 ? lower : lower + 1]
    }

    /// Closer than this to a filmed frame, the filmed frame is drawn as it is.
    private static let onFrame = 0.001
}

enum RInkFilms {
    /// The new still drawing of a glyph, or nil when the glyph keeps the older engine's drawing.
    static func still(_ icon: String) -> RInkFilmFrame? {
        catalog.stills[icon]
    }

    /// True when the glyph has a new drawing: its older tracks no longer match it.
    static func covers(_ icon: String) -> Bool {
        catalog.stills[icon] != nil
    }

    /// The first frame of the glyph's film of this kind, without opening the films (a first render draws it).
    static func opening(_ icon: String, _ kind: RInkTrack.Kind) -> RInkFilmFrame? {
        catalog.openings[Catalog.key(icon, kind)]
    }

    static func motion(_ icon: String, _ kind: RInkTrack.Kind) -> RInkFilm? {
        films.first { $0.icon == icon && $0.kind == kind }
    }

    /// The film that changes `from` into `to` (each direction is its own film).
    static func pair(from: String, to: String) -> RInkFilm? {
        films.first { $0.kind == .pair && $0.from == from && $0.to == to }
    }

    static var filmNames: [String] {
        films.map(\.name)
    }

    static var stillNames: [String] {
        Array(catalog.stills.keys)
    }

    /// Opens the catalogue and the films off the main thread, once (the app calls it at launch, every icon's
    /// onAppear calls it again for free).
    static func prewarm() {
        _ = warmup
    }

    private static let warmup: Void = {
        Task.detached(priority: .utility) {
            _ = catalog.stills.count
            _ = films.count
        }
    }()

    struct Catalog {
        var stills: [String: RInkFilmFrame] = [:]
        var openings: [String: RInkFilmFrame] = [:]
        /// Where the films start in the open file.
        var filmsAt = 0

        static func key(_ icon: String, _ kind: RInkTrack.Kind) -> String {
            "\(icon)/\(kind.rawValue)"
        }
    }

    private static let catalog: Catalog = {
        guard let raw = inflate(), let catalog = readCatalog(raw) else {
            assertionFailure("RInkFilms.bin is missing or unreadable: every glyph falls back to the older drawings")
            return Catalog()
        }
        return catalog
    }()

    private static let films: [RInkFilm] = {
        guard catalog.filmsAt > 0, let raw = inflate() else { return [] }
        return readFilms(raw, at: catalog.filmsAt)
    }()

    private static func inflate() -> Foundation.Data? {
        guard let url = Bundle.main.url(forResource: "RInkFilms", withExtension: "bin"),
              let packed = try? Foundation.Data(contentsOf: url, options: .mappedIfSafe)
        else {
            return nil
        }
        return try? (packed as NSData).decompressed(using: .zlib) as Foundation.Data
    }

    /// The stills, and each film's header and first frame; the rest of every film is stepped over, not built.
    static func readCatalog(_ raw: Foundation.Data) -> Catalog? {
        var reader = RInkFilmReader(raw)
        guard reader.tag() == "INKF", reader.u32() == 1 else { return nil }
        var out = Catalog()
        for _ in 0 ..< reader.count32(minimum: RInkFilmReader.stillSize) {
            let name = reader.string()
            out.stills[name] = reader.frame()
            if reader.broken {
                return nil
            }
        }
        out.filmsAt = reader.offset
        for _ in 0 ..< reader.count32(minimum: RInkFilmReader.filmSize) {
            guard let header = reader.filmHeader() else { return nil }
            let count = reader.count32(minimum: RInkFilmReader.frameSize)
            for index in 0 ..< count {
                if index == 0 {
                    out.openings[Catalog.key(header.icon, header.kind)] = reader.frame()
                } else {
                    reader.skipFrame()
                }
                if reader.broken {
                    return nil
                }
            }
        }
        return reader.broken ? nil : out
    }

    static func readFilms(_ raw: Foundation.Data, at offset: Int) -> [RInkFilm] {
        var reader = RInkFilmReader(raw, at: offset)
        var out: [RInkFilm] = []
        for _ in 0 ..< reader.count32(minimum: RInkFilmReader.filmSize) {
            guard let header = reader.filmHeader() else { break }
            var frames: [RInkFilmFrame] = []
            for _ in 0 ..< reader.count32(minimum: RInkFilmReader.frameSize) {
                frames.append(reader.frame())
                if reader.broken {
                    break
                }
            }
            guard !reader.broken else { break }
            guard !frames.isEmpty else { continue }
            out.append(RInkFilm(
                name: header.name, icon: header.icon, from: header.from, to: header.to, kind: header.kind, ms: header.ms, frames: frames
            ))
        }
        return out
    }
}

/// Little-endian reader over RInkFilms.bin (format in tools/ink/films/pack.mjs). A count the rest of the file cannot
/// hold, or a read past its end, marks the reader `broken` and returns nothing, so a damaged file ends the load
/// instead of trapping or looping.
struct RInkFilmReader {
    struct FilmHeader {
        let name: String
        let icon: String
        let from: String?
        let to: String?
        let kind: RInkTrack.Kind
        let ms: Double
    }

    /// The fewest bytes each record can take: a still (name length, clip and op counts), a film's header, a frame
    /// (its two counts), a path (its float count), an op (type, pad, clip, width, path).
    static let stillSize = 6
    static let filmSize = 24
    static let frameSize = 4
    static let pathSize = 4
    static let opSize = 12

    private let data: Foundation.Data
    private(set) var offset = 0
    private(set) var broken = false

    init(_ data: Foundation.Data, at offset: Int = 0) {
        self.data = data
        self.offset = offset
    }

    private var remaining: Int {
        max(0, data.count - offset)
    }

    mutating func tag() -> String {
        guard take(4) else { return "" }
        let start = data.startIndex + offset - 4
        return String(bytes: data[start ..< start + 4], encoding: .utf8) ?? ""
    }

    mutating func skip(_ count: Int) {
        _ = take(count)
    }

    mutating func u8() -> UInt8 {
        guard take(1) else { return 0 }
        return data[data.startIndex + offset - 1]
    }

    mutating func u16() -> UInt16 {
        load(UInt16.self)
    }

    mutating func u32() -> UInt32 {
        load(UInt32.self)
    }

    mutating func i16() -> Int16 {
        Int16(bitPattern: load(UInt16.self))
    }

    mutating func f32() -> Float {
        Float(bitPattern: load(UInt32.self))
    }

    /// A u16 count of records at least `minimum` bytes each, or 0 (and broken) when the rest of the file can't hold them.
    mutating func count16(minimum: Int) -> Int {
        checked(Int(u16()), minimum: minimum)
    }

    mutating func count32(minimum: Int) -> Int {
        checked(Int(u32()), minimum: minimum)
    }

    mutating func string() -> String {
        let count = Int(u16())
        guard take(count) else { return "" }
        let start = data.startIndex + offset - count
        return String(bytes: data[start ..< start + count], encoding: .utf8) ?? ""
    }

    mutating func filmHeader() -> FilmHeader? {
        let name = string()
        let icon = string()
        let from = string()
        let to = string()
        let kind = RInkTrack.Kind(rawValue: u8()) ?? .act
        skip(3) // zero padding (pack.mjs writes three zero bytes; the films carry no stroke weight of their own)
        let ms = Double(f32())
        _ = f32() // fps: the frames span the film evenly
        guard !broken, ms.isFinite, ms > 0 else { return nil }
        return FilmHeader(name: name, icon: icon, from: from.isEmpty ? nil : from, to: to.isEmpty ? nil : to, kind: kind, ms: ms)
    }

    mutating func frame() -> RInkFilmFrame {
        var clips: [Path] = []
        for _ in 0 ..< count16(minimum: Self.pathSize) {
            clips.append(path())
            if broken {
                break
            }
        }
        var ops: [RInkFilmFrame.Operation] = []
        for _ in 0 ..< count16(minimum: Self.opSize) {
            let type = u8()
            skip(1)
            let clip = Int(i16())
            let width = CGFloat(f32())
            let path = path()
            if broken {
                break
            }
            let paint: RInkFilmFrame.Paint = switch type {
            case 1: .evenOdd
            case 2: .stroke(width)
            default: .fill
            }
            ops.append(RInkFilmFrame.Operation(paint: paint, clip: clip, path: path))
        }
        return RInkFilmFrame(clips: clips, ops: ops)
    }

    /// Steps over a frame without building it.
    mutating func skipFrame() {
        for _ in 0 ..< count16(minimum: Self.pathSize) {
            skip(count32(minimum: 4) * 4)
            if broken {
                return
            }
        }
        for _ in 0 ..< count16(minimum: Self.opSize) {
            skip(8)
            skip(count32(minimum: 4) * 4)
            if broken {
                return
            }
        }
    }

    /// Commands as floats: 0 x y move, 1 x y line, 2 x1 y1 x2 y2 x y cubic, 3 close. A command that is not a whole
    /// number, or whose operands run past this path, ends the path where it is.
    private mutating func path() -> Path {
        let count = count32(minimum: 4)
        let start = offset
        guard count > 0, take(count * 4) else { return Path() }
        return data.withUnsafeBytes { raw -> Path in
            func value(_ index: Int) -> CGFloat {
                CGFloat(Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: start + index * 4, as: UInt32.self))))
            }
            var path = Path()
            var index = 0
            while index < count {
                guard let command = Int(exactly: value(index)) else { break }
                index += 1
                let operands = command == 2 ? 6 : (command == 0 || command == 1 ? 2 : 0)
                guard index + operands <= count else { break }
                switch command {
                case 0:
                    path.move(to: CGPoint(x: value(index), y: value(index + 1)))
                case 1:
                    path.addLine(to: CGPoint(x: value(index), y: value(index + 1)))
                case 2:
                    path.addCurve(
                        to: CGPoint(x: value(index + 4), y: value(index + 5)),
                        control1: CGPoint(x: value(index), y: value(index + 1)),
                        control2: CGPoint(x: value(index + 2), y: value(index + 3))
                    )
                default:
                    path.closeSubpath()
                }
                index += operands
            }
            return path
        }
    }

    /// Moves past `count` bytes when they are there; otherwise marks the reader broken and stays put.
    private mutating func take(_ count: Int) -> Bool {
        guard !broken, count >= 0, count <= remaining else {
            broken = true
            return false
        }
        offset += count
        return true
    }

    private mutating func checked(_ count: Int, minimum: Int) -> Int {
        guard !broken, count <= remaining / max(minimum, 1) else {
            broken = true
            return 0
        }
        return count
    }

    private mutating func load<T: FixedWidthInteger>(_: T.Type) -> T {
        let size = MemoryLayout<T>.size
        guard take(size) else { return 0 }
        let start = offset - size
        return data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: start, as: T.self)) }
    }
}
