//
//  RInkStore.swift
//  The ink icons' data (F133, PLAN.md §3, X9 and X10): every icon's still outline and every motion track,
//  exactly as the ink engine filmed and exported them (pipeline/icon-motion), packed by
//  tools/ink/pack_ink.py into two resources next to this file. What is approved on the film strip is what
//  ships: the app plays these shapes and has no second copy of any motion.
//
//  Stills load on the first icon drawn (106 KB, read as is). Tracks load on the first motion, or ahead of
//  it from `RInkStore.prewarm()` at launch (222 KB of DEFLATE, 1.7 MB once open).
//
import Foundation
import SwiftUI

/// One step of a track: the shader's primitives and polygon edges at one moment.
struct RInkStep {
    let prims: [Float]
    let edges: [Float]
    let morph: Float
    let neck: Float

    /// The step between two others, when both are the same shapes (the usual case); otherwise the nearer one.
    static func blend(_ a: RInkStep, _ b: RInkStep, _ t: Float) -> RInkStep {
        guard t > 0.001 else { return a }
        guard t < 0.999 else { return b }
        guard a.prims.count == b.prims.count, a.edges.count == b.edges.count, sameLayout(a.prims, b.prims) else {
            return t < 0.5 ? a : b
        }
        return RInkStep(
            prims: lerp(a.prims, b.prims, t),
            edges: lerp(a.edges, b.edges, t),
            morph: a.morph + (b.morph - a.morph) * t,
            neck: a.neck + (b.neck - a.neck) * t
        )
    }

    /// Same primitive types, groups, flags and polygon edge ranges, in the same order: only positions and sizes differ.
    private static func sameLayout(_ a: [Float], _ b: [Float]) -> Bool {
        var j = 0
        while j < a.count {
            // type, group, flags; and for a polygon (type 3) its edge count and first edge
            if a[j] != b[j] || a[j + 1] != b[j + 1] || a[j + 3] != b[j + 3] {
                return false
            }
            if a[j] > 2.5, a[j + 4] != b[j + 4] || a[j + 5] != b[j + 5] {
                return false
            }
            j += 12
        }
        return true
    }

    private static func lerp(_ a: [Float], _ b: [Float], _ t: Float) -> [Float] {
        var out = a
        for index in out.indices {
            out[index] += (b[index] - a[index]) * t
        }
        return out
    }
}

/// One motion of one icon (PLAN.md §2): `pair` is a change from one glyph to another, `act` the control
/// was used, `arrive` a status appeared, `ambient` the listening mic, `drive` follows a finger or a value,
/// `select` a tab coming alive.
struct RInkTrack {
    enum Kind: UInt8 {
        case pair = 0, act, arrive, ambient, drive, select
    }

    let name: String
    let icon: String
    /// For a pair, the glyph at progress 0 and the glyph at progress 1.
    let from: String?
    let to: String?
    let kind: Kind
    /// Baked tracks carry their own timing and are played straight over `ms`; driven ones get the app's curve.
    let baked: Bool
    /// The stroke weight is part of the track (the tabs' select and deselect).
    let weighted: Bool
    let ms: Double
    let steps: [RInkStep]

    /// The track at a progress from 0 to 1, between its 65 steps.
    func step(at progress: Double) -> RInkStep {
        let position = min(max(progress, 0), 1) * Double(steps.count - 1)
        let lower = Int(position.rounded(.down))
        let upper = min(lower + 1, steps.count - 1)
        return RInkStep.blend(steps[lower], steps[upper], Float(position - Double(lower)))
    }
}

enum RInkStore {

    // MARK: stills

    /// Each icon's still outline on the 24 grid, filled even-odd.
    @MainActor static func still(_ icon: String) -> Path? {
        if let path = stillPaths[icon] {
            return path
        }
        guard let points = stillPoints[icon] else {
            return nil
        }
        var path = Path()
        for subpath in points where subpath.count > 2 {
            path.addLines(subpath)
            path.closeSubpath()
        }
        stillPaths[icon] = path
        return path
    }

    /// Every icon that has a drawing.
    static var icons: [String] {
        Array(stillPoints.keys)
    }

    @MainActor private static var stillPaths: [String: Path] = [:]

    private static let stillPoints: [String: [[CGPoint]]] = {
        guard let url = Bundle.main.url(forResource: "RInkStills", withExtension: "bin"),
              let data = try? Data(contentsOf: url, options: .mappedIfSafe)
        else {
            return [:]
        }
        var reader = RInkReader(data)
        guard reader.tag() == "INKS", reader.u32() == 1 else {
            return [:]
        }
        var out: [String: [[CGPoint]]] = [:]
        for _ in 0 ..< reader.u32() {
            let icon = reader.string()
            var subpaths: [[CGPoint]] = []
            for _ in 0 ..< reader.u32() {
                let floats = reader.floats(Int(reader.u32()) * 2)
                subpaths.append(stride(from: 0, to: floats.count, by: 2).map { CGPoint(x: CGFloat(floats[$0]), y: CGFloat(floats[$0 + 1])) })
            }
            out[icon] = subpaths
        }
        return out
    }()

    // MARK: tracks

    static func track(_ name: String) -> RInkTrack? {
        tracks[name]
    }

    /// The track that changes `from` into `to`, and whether it plays forward (false: backwards from 1 to 0).
    static func pair(from: String, to: String) -> (track: RInkTrack, forward: Bool)? {
        for track in tracks.values where track.kind == .pair {
            if track.from == from, track.to == to {
                return (track, true)
            }
            if track.from == to, track.to == from {
                return (track, false)
            }
        }
        return nil
    }

    /// The icon's own motion of one kind (its `act`, `arrive`, `select`...).
    static func motion(_ icon: String, _ kind: RInkTrack.Kind) -> RInkTrack? {
        tracks.values.first { $0.icon == icon && $0.kind == kind }
    }

    /// A tab's deselect: the stroke easing back (a drive track named `<icon>/deselect`).
    static func deselect(_ icon: String) -> RInkTrack? {
        tracks["\(icon)/deselect"]
    }

    static var trackNames: [String] {
        Array(tracks.keys)
    }

    /// Opens the tracks and compiles the shader ahead of the first motion (the first icon drawn calls it).
    @MainActor static func prewarm() {
        guard !warmed else { return }
        warmed = true
        Task.detached(priority: .utility) {
            _ = tracks.count
        }
        let shader = ShaderLibrary.rInk(
            .float2(0, 0), .float2(1, 1), .float(1), .color(.clear), .float(0), .float(1), .float(0),
            .floatArray(RInkMetrics.noPrims), .floatArray(RInkMetrics.noEdges)
        )
        Task { try? await shader.compile(as: .colorEffect) }
    }

    @MainActor private static var warmed = false

    private static let tracks: [String: RInkTrack] = {
        guard let url = Bundle.main.url(forResource: "RInkTracks", withExtension: "bin"),
              let packed = try? Data(contentsOf: url, options: .mappedIfSafe),
              let data = try? (packed as NSData).decompressed(using: .zlib) as Data
        else {
            return [:]
        }
        var reader = RInkReader(data)
        guard reader.tag() == "INKT", reader.u32() == 1 else {
            return [:]
        }
        var out: [String: RInkTrack] = [:]
        for _ in 0 ..< reader.u32() {
            let name = reader.string()
            let from = reader.string()
            let to = reader.string()
            let kind = RInkTrack.Kind(rawValue: reader.u8()) ?? .act
            let baked = reader.u8() == 1
            let weighted = reader.u8() == 1
            _ = reader.u8()
            let ms = Double(reader.f32())
            var steps: [RInkStep] = []
            for _ in 0 ..< reader.u32() {
                let primCount = Int(reader.u32())
                let edgeCount = Int(reader.u32())
                let morph = reader.f32()
                let neck = reader.f32()
                steps.append(RInkStep(prims: reader.floats(primCount), edges: reader.floats(edgeCount), morph: morph, neck: neck))
            }
            guard !steps.isEmpty else { continue }
            let icon = String(name.split(separator: "/").first ?? "")
            out[name] = RInkTrack(
                name: name, icon: icon, from: from.isEmpty ? nil : from, to: to.isEmpty ? nil : to,
                kind: kind, baked: baked, weighted: weighted, ms: ms, steps: steps
            )
        }
        return out
    }()
}

/// Little-endian reader over the packed resources.
private struct RInkReader {
    private let data: Data
    private var offset = 0

    init(_ data: Data) {
        self.data = data
    }

    mutating func tag() -> String {
        guard offset + 4 <= data.count else { return "" }
        defer { offset += 4 }
        return String(bytes: data[data.startIndex + offset ..< data.startIndex + offset + 4], encoding: .utf8) ?? ""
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

    mutating func f32() -> Float {
        Float(bitPattern: load(UInt32.self))
    }

    mutating func string() -> String {
        let count = Int(u16())
        guard offset + count <= data.count else { return "" }
        defer { offset += count }
        return String(bytes: data[data.startIndex + offset ..< data.startIndex + offset + count], encoding: .utf8) ?? ""
    }

    mutating func floats(_ count: Int) -> [Float] {
        guard count > 0, offset + count * 4 <= data.count else { return [] }
        let start = offset
        offset += count * 4
        return data.withUnsafeBytes { raw in
            (0 ..< count).map { Float(bitPattern: UInt32(littleEndian: raw.loadUnaligned(fromByteOffset: start + $0 * 4, as: UInt32.self))) }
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
