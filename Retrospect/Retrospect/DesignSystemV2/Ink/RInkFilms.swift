//
//  RInkFilms.swift
//  The founder's approved ink icons (19 Nov, the Ink Cover Flow defaults): every new still drawing and every motion
//  film, exactly as filmed. Each film is the approved module played at app speed (its springs scale with the clock),
//  sampled at 120 fps and packed by pipeline/plans/icon-motion-17nov/port-19nov/pack.mjs into RInkFilms.bin.
//  A frame is a short display list (fill, even-odd fill, round-capped stroke, each optionally clipped), so the app
//  draws the same geometry the films were made from: no second copy of any motion, no shader.
//
//  Where a glyph has a drawing here it replaces the older engine's still and tracks (RInkStore): a change with no
//  film here cross-fades rather than play an old track that ends on the old drawing.
//
import Foundation
import SwiftUI

/// One frame of a film: clip shapes and the operations that paint the ink.
struct RInkFilmFrame {
    enum Paint {
        case fill, evenOdd, stroke(CGFloat)
    }

    struct Op {
        let paint: Paint
        let clip: Int
        let path: Path
    }

    let clips: [Path]
    let ops: [Op]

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
                let clip = clips[op.clip]
                context.drawLayer { layer in
                    layer.clip(to: clip)
                    Self.paint(op, in: &layer, shading: shading, ratio: ratio, grow: grow)
                }
            } else {
                Self.paint(op, in: &context, shading: shading, ratio: ratio, grow: grow)
            }
        }
    }

    private static func paint(_ op: Op, in context: inout GraphicsContext, shading: GraphicsContext.Shading, ratio: CGFloat, grow: CGFloat) {
        switch op.paint {
        case .fill, .evenOdd:
            let evenOdd: Bool = if case .evenOdd = op.paint { true } else { false }
            context.fill(op.path, with: shading, style: FillStyle(eoFill: evenOdd))
            if grow > 0.01 {
                context.stroke(op.path, with: shading, style: StrokeStyle(lineWidth: grow, lineCap: .round, lineJoin: .round))
            }
        case let .stroke(width):
            context.stroke(op.path, with: shading, style: StrokeStyle(lineWidth: width * ratio, lineCap: .round, lineJoin: .round))
        }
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
    let frames: [RInkFilmFrame]

    /// The frame at a progress from 0 to 1 (the nearest of the 120 fps frames).
    func frame(at progress: Double) -> RInkFilmFrame {
        let index = Int((min(max(progress, 0), 1) * Double(frames.count - 1)).rounded())
        return frames[index]
    }
}

enum RInkFilms {
    /// The new still drawing of a glyph, or nil when the glyph keeps the older engine's drawing.
    static func still(_ icon: String) -> RInkFilmFrame? {
        data.stills[icon]
    }

    /// True when the glyph has a new drawing: its older tracks no longer match it.
    static func covers(_ icon: String) -> Bool {
        data.stills[icon] != nil
    }

    static func motion(_ icon: String, _ kind: RInkTrack.Kind) -> RInkFilm? {
        data.films.first { $0.icon == icon && $0.kind == kind }
    }

    /// The film that changes `from` into `to` (each direction is its own film).
    static func pair(from: String, to: String) -> RInkFilm? {
        data.films.first { $0.kind == .pair && $0.from == from && $0.to == to }
    }

    static var filmNames: [String] {
        data.films.map(\.name)
    }

    /// Opens the films off the main thread ahead of the first icon.
    static func prewarm() {
        Task.detached(priority: .utility) {
            _ = data.films.count
        }
    }

    private struct Data {
        var stills: [String: RInkFilmFrame] = [:]
        var films: [RInkFilm] = []
    }

    private static let data: Data = load()

    private static func load() -> Data {
        guard let url = Bundle.main.url(forResource: "RInkFilms", withExtension: "bin"),
              let packed = try? Foundation.Data(contentsOf: url, options: .mappedIfSafe),
              let raw = try? (packed as NSData).decompressed(using: .zlib) as Foundation.Data
        else {
            return Data()
        }
        var reader = FilmReader(raw)
        guard reader.tag() == "INKF", reader.u32() == 1 else {
            return Data()
        }
        var out = Data()
        for _ in 0 ..< reader.u32() {
            let name = reader.string()
            out.stills[name] = reader.frame()
        }
        for _ in 0 ..< reader.u32() {
            let name = reader.string()
            let icon = reader.string()
            let from = reader.string()
            let to = reader.string()
            let kind = RInkTrack.Kind(rawValue: reader.u8()) ?? .act
            reader.skip(3)
            let ms = Double(reader.f32())
            _ = reader.f32() // fps: the frames span the film evenly
            var frames: [RInkFilmFrame] = []
            for _ in 0 ..< reader.u32() {
                frames.append(reader.frame())
            }
            guard !frames.isEmpty else { continue }
            out.films.append(RInkFilm(name: name, icon: icon, from: from.isEmpty ? nil : from, to: to.isEmpty ? nil : to, kind: kind, ms: ms, frames: frames))
        }
        return out
    }
}

/// Little-endian reader over RInkFilms.bin (format in pack.mjs).
private struct FilmReader {
    private let data: Foundation.Data
    private var offset = 0

    init(_ data: Foundation.Data) {
        self.data = data
    }

    mutating func tag() -> String {
        guard offset + 4 <= data.count else { return "" }
        defer { offset += 4 }
        return String(bytes: data[data.startIndex + offset ..< data.startIndex + offset + 4], encoding: .utf8) ?? ""
    }

    mutating func skip(_ count: Int) {
        offset += count
    }

    mutating func u8() -> UInt8 {
        guard offset + 1 <= data.count else { return 0 }
        defer { offset += 1 }
        return data[data.startIndex + offset]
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

    mutating func string() -> String {
        let count = Int(u16())
        guard offset + count <= data.count else { return "" }
        defer { offset += count }
        return String(bytes: data[data.startIndex + offset ..< data.startIndex + offset + count], encoding: .utf8) ?? ""
    }

    mutating func frame() -> RInkFilmFrame {
        var clips: [Path] = []
        for _ in 0 ..< u16() {
            clips.append(path())
        }
        var ops: [RInkFilmFrame.Op] = []
        for _ in 0 ..< u16() {
            let type = u8()
            skip(1)
            let clip = Int(i16())
            let width = CGFloat(f32())
            let path = path()
            let paint: RInkFilmFrame.Paint = switch type {
            case 1: .evenOdd
            case 2: .stroke(width)
            default: .fill
            }
            ops.append(RInkFilmFrame.Op(paint: paint, clip: clip, path: path))
        }
        return RInkFilmFrame(clips: clips, ops: ops)
    }

    /// Commands as floats: 0 x y move, 1 x y line, 2 x1 y1 x2 y2 x y cubic, 3 close.
    private mutating func path() -> Path {
        let count = Int(u32())
        guard count > 0, offset + count * 4 <= data.count else { return Path() }
        let start = offset
        offset += count * 4
        return data.withUnsafeBytes { raw -> Path in
            func value(_ index: Int) -> CGFloat {
                CGFloat(Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: start + index * 4, as: UInt32.self))))
            }
            var path = Path()
            var index = 0
            while index < count {
                let command = Int(value(index))
                index += 1
                switch command {
                case 0:
                    path.move(to: CGPoint(x: value(index), y: value(index + 1)))
                    index += 2
                case 1:
                    path.addLine(to: CGPoint(x: value(index), y: value(index + 1)))
                    index += 2
                case 2:
                    path.addCurve(
                        to: CGPoint(x: value(index + 4), y: value(index + 5)),
                        control1: CGPoint(x: value(index), y: value(index + 1)),
                        control2: CGPoint(x: value(index + 2), y: value(index + 3))
                    )
                    index += 6
                default:
                    path.closeSubpath()
                }
            }
            return path
        }
    }

    private mutating func load<T: FixedWidthInteger>(_: T.Type) -> T {
        let size = MemoryLayout<T>.size
        guard offset + size <= data.count else { return 0 }
        let start = offset
        offset += size
        return data.withUnsafeBytes { T(littleEndian: $0.loadUnaligned(fromByteOffset: start, as: T.self)) }
    }
}
