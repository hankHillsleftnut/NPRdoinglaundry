//
//  RListeningGlowEngine.swift
//  F257: the listening glow's engine (RListeningGlow.swift has the values, the meter and the live host):
//  the lab's target engine copied out of Proto verbatim (Glow Lab still draws from its own copy).
//
import SwiftUI
import UIKit

// MARK: Lights drawn once

/// The engine's bitmaps, each drawn once and kept (the lab's ProtoGlowSprite helpers, verbatim).
@MainActor
enum RListeningGlowSprite {
    private static var kept: [String: UIImage] = [:]
    /// The halo is the one sprite keyed by the bar's size, so only the latest is kept.
    private static var lastHalo: (key: String, image: UIImage)?

    static func image(_ key: String, size: CGSize, tinted: Bool = true, draw: (CGContext) -> Void) -> UIImage {
        if let image = kept[key] {
            return image
        }
        let image = render(size: size, tinted: tinted, draw: draw)
        kept[key] = image
        return image
    }

    private static func render(size: CGSize, tinted: Bool, draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        // a soft light holds no detail: one pixel a point is enough
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format)
            .image { draw($0.cgContext) }
            .withRenderingMode(tinted ? .alwaysTemplate : .alwaysOriginal)
    }

    static func smoothstep(_ from: Double, _ to: Double, _ value: Double) -> Double {
        let t = min(max((value - from) / (to - from), 0), 1)
        return t * t * (3 - 2 * t)
    }

    struct RGB {
        let r: Double
        let g: Double
        let b: Double
    }

    static func rgb(_ hex: String) -> RGB {
        let v = UInt32(hex, radix: 16) ?? 0
        return RGB(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }

    static func color(_ hex: String) -> Color {
        Color(uiColor: uiColor(hex)) // literal-ok: his hex values, F257
    }

    static func uiColor(_ hex: String, alpha: Double = 1) -> UIColor {
        let c = rgb(hex)
        return UIColor(red: c.r, green: c.g, blue: c.b, alpha: alpha) // literal-ok: his hex values, F257
    }

    /// A round light: full in the middle, a Gaussian falloff that reaches exactly nothing at its rim.
    static var orb: UIImage {
        let side: CGFloat = 256
        return image("orb", size: CGSize(width: side, height: side)) { context in
            let sharpness = 3.4
            let floor = exp(-sharpness)
            let colors = (0 ... 31).map { index -> CGColor in
                let r = Double(index) / 31
                return UIColor(white: 1, alpha: CGFloat((exp(-sharpness * r * r) - floor) / (1 - floor))).cgColor // literal-ok: a white light
            }
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else { return }
            let centre = CGPoint(x: side / 2, y: side / 2)
            context.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: side / 2, options: [])
        }
    }

    /// OKLCH to sRGB: the warm lights are mixed in a perceptual space, so they never pass through green or grey.
    static func oklch(lightness: Double, chroma: Double, hue: Double, alpha: Double) -> CGColor {
        let a = chroma * cos(hue * .pi / 180)
        let b = chroma * sin(hue * .pi / 180)
        let l = pow(lightness + 0.3963377774 * a + 0.2158037573 * b, 3)
        let m = pow(lightness - 0.1055613458 * a - 0.0638541728 * b, 3)
        let s = pow(lightness - 0.0894841775 * a - 1.2914855480 * b, 3)
        func encode(_ linear: Double) -> CGFloat {
            let v = min(max(linear, 0), 1)
            return CGFloat(v <= 0.0031308 ? 12.92 * v : 1.055 * pow(v, 1 / 2.4) - 0.055)
        }
        return UIColor(
            red: encode(4.0767416621 * l - 3.3077115913 * m + 0.2309699292 * s), // literal-ok: OKLCH maths
            green: encode(-1.2684380046 * l + 2.6097574011 * m - 0.3413193965 * s),
            blue: encode(-0.0041960863 * l - 0.7034186147 * m + 1.7076147010 * s),
            alpha: alpha
        ).cgColor
    }

    /// A warm light: `hue` at its heart, turning through pink and violet to the glow's blue toward its rim;
    /// `sharpness` its falloff; `wells` (core, pink, violet, blue) colours it from the ramp instead.
    static func warm(hue: Double, sharpness: Double, wells: [String]?) -> UIImage {
        let key = "warm \(Int(hue)) \(Int(sharpness * 10)) \(wells?.joined() ?? "")"
        return image(key, size: CGSize(width: 192, height: 192), tinted: false) { context in
            let floor = exp(-sharpness)
            let colors = (0 ... 31).map { index -> CGColor in
                let r = Double(index) / 31
                let alpha = 0.9 * (exp(-sharpness * r * r) - floor) / (1 - floor)
                let turn = smoothstep(0.22, 0.92, r)
                if let wells {
                    let stops = wells.map(rgb)
                    let x = turn * Double(stops.count - 1)
                    let i = min(Int(x), stops.count - 2)
                    let f = x - Double(i)
                    let a = stops[i], b = stops[i + 1]
                    return UIColor( // literal-ok: mixed from his ramp
                        red: a.r + (b.r - a.r) * f, green: a.g + (b.g - a.g) * f, blue: a.b + (b.b - a.b) * f, alpha: alpha
                    ).cgColor
                }
                return oklch(lightness: 0.76 + (0.72 - 0.76) * turn, chroma: 0.16 + (0.13 - 0.16) * turn, hue: hue + (-115 - hue) * turn, alpha: alpha)
            }
            guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: nil) else { return }
            let centre = CGPoint(x: 96, y: 96)
            context.drawRadialGradient(gradient, startCenter: centre, startRadius: 0, endCenter: centre, endRadius: 96, options: [])
        }
    }

    static func haloPad(_ sigma: CGFloat) -> CGFloat {
        (sigma * 3).rounded(.up)
    }

    /// The box's own pill, blurred (a Gaussian of `sigma`), on a canvas `haloPad` wider all round.
    static func halo(box: CGSize, sigma: CGFloat) -> UIImage {
        let pad = haloPad(sigma)
        let size = CGSize(width: box.width + pad * 2, height: box.height + pad * 2)
        let key = "halo \(Int(box.width)) \(Int(box.height)) \(sigma)"
        if let lastHalo, lastHalo.key == key {
            return lastHalo.image
        }
        let image = render(size: size, tinted: true) { context in
            // the pill is drawn off the canvas; only its shadow (the blur) lands on it
            let away = size.width + 64
            context.setShadow(offset: CGSize(width: away, height: 0), blur: sigma * 2, color: UIColor.white.cgColor)
            let rect = CGRect(x: pad - away, y: pad, width: box.width, height: box.height)
            context.addPath(RListeningGlowRimShape.outline(in: rect))
            context.setFillColor(UIColor.white.cgColor)
            context.fillPath()
        }
        lastHalo = (key, image)
        return image
    }

    /// Fine monochrome grain, drawn once per scale and tiled.
    static func grain(scale: Double) -> UIImage {
        let side = 96
        let key = "grain \(Int(scale * 4))"
        if let image = kept[key] {
            return image
        }
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        var seed: UInt32 = 2_463_534_242
        for i in 0 ..< side * side {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            let v = UInt8(seed & 0xFF)
            bytes[i * 4] = v; bytes[i * 4 + 1] = v; bytes[i * 4 + 2] = v; bytes[i * 4 + 3] = 255
        }
        guard let provider = CGDataProvider(data: Data(bytes) as CFData),
              let cg = CGImage(
                  width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4,
                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                  provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
              ) else { return UIImage() }
        let image = UIImage(cgImage: cg, scale: CGFloat(max(scale, 0.25)) * 2, orientation: .up)
        kept[key] = image
        return image
    }

    static func blendMode(_ i: Int) -> BlendMode {
        switch i {
        case 1: .screen
        case 2: .plusLighter
        case 3: .softLight
        case 4: .multiply
        default: .normal
        }
    }
}

// MARK: The lights

/// The target engine (the lab's GlowLabTargetView, verbatim): five blues round the pill, the warm
/// lights above it (coral x −50, amber x 40, for a 302 pt box), and the blue halo hugging it.
struct RListeningGlowLights: View {
    let style: RListeningGlowStyle
    let box: CGSize
    let light: CGFloat
    let time: Double
    let still: Bool

    private struct Light {
        var warm: Double? // hue; nil for a blue
        var deep = false
        var size: CGSize
        var home: CGPoint
        var sway: CGSize
        var period: Double
        var phase: Double
        var dim: CGFloat
        var bright: CGFloat
        var coral = false
    }

    private func mix(_ from: CGFloat, _ to: CGFloat) -> CGFloat {
        from + (to - from) * light
    }

    /// The halo's scale for a rise of `rise` points over a side; an empty first layout gives no NaN.
    static func haloStretch(_ rise: CGFloat, over side: CGFloat) -> CGFloat {
        1 + rise / max(side, 1)
    }

    private var blues: [Light] {
        let k = CGFloat(style.tBlueSize)
        return [
            Light(
                size: CGSize(width: 150 * k, height: 122 * k), home: CGPoint(x: -128, y: 2), sway: CGSize(width: 14, height: 4),
                period: 11, phase: 0, dim: 0.55,
                bright: 1
            ),
            Light(
                size: CGSize(width: 104 * k, height: 108 * k), home: CGPoint(x: 112, y: 0), sway: CGSize(width: 8, height: 4),
                period: 13, phase: 2.1, dim: 0.5,
                bright: 1
            ),
            Light(
                deep: true, size: CGSize(width: 200 * k, height: 70 * k), home: CGPoint(x: -52, y: 22),
                sway: CGSize(width: 36, height: 2), period: 9, phase: 1.3,
                dim: 0.6, bright: 1
            ),
            Light(
                deep: true, size: CGSize(width: 170 * k, height: 66 * k), home: CGPoint(x: 50, y: 22),
                sway: CGSize(width: 30, height: 2), period: 12, phase: 4.4,
                dim: 0.6, bright: 1
            ),
            Light(
                size: CGSize(width: 150 * k, height: 88 * k), home: CGPoint(x: -10, y: -14), sway: CGSize(width: 72, height: 4),
                period: 14, phase: 5.2, dim: 0.2,
                bright: 0.75
            ),
        ]
    }

    /// The warm lights: sunset's coral (x −50) and amber (x 40), or more, spread between them.
    private var warms: [Light] {
        let n = max(style.tCount, 1)
        let coral = Light(
            warm: style.tCoralHue, size: CGSize(width: 128, height: 84), home: CGPoint(x: -50, y: -24),
            sway: CGSize(width: 56, height: 5), period: 11, phase: 3.3, dim: 0.55, bright: 1, coral: true
        )
        let amber = Light(
            warm: style.tAmberHue, size: CGSize(width: 210, height: 66), home: CGPoint(x: 40, y: -31),
            sway: CGSize(width: 30, height: 3), period: 13, phase: 0.7, dim: 0.55, bright: 1
        )
        let mid = (coral.home.x + amber.home.x) / 2
        return (0 ..< n).map { i in
            let t = n == 1 ? 1.0 : Double(i) / Double(n - 1)
            var l = n == 1 ? amber : (i % 2 == 0 ? coral : amber)
            if n > 2 {
                l.coral = i % 2 == 0
            }
            let x = coral.home.x + (amber.home.x - coral.home.x) * CGFloat(t)
            let y = coral.home.y + (amber.home.y - coral.home.y) * CGFloat(t)
            l.home = CGPoint(x: mid + (x - mid) * CGFloat(style.tSpacing) + CGFloat(style.tShift) * 60, y: y - CGFloat(style.tLift))
            let variation = 1 + CGFloat(style.tSizeVariation) * (l.coral ? -1 : 1)
            let w = l.size.width * CGFloat(style.tSize) * variation * CGFloat(style.tStretch).squareRoot()
            let h = l.size.height * CGFloat(style.tSize) * variation / CGFloat(style.tStretch).squareRoot()
            l.size = CGSize(width: w, height: h)
            l.phase += Double(i) * 1.7
            return l
        }
    }

    private func wells(_ l: Light) -> [String]? {
        guard style.tUseWells, style.stops.count >= 7 else { return nil }
        let s = style.stops
        return l.coral ? [s[4].hex, s[3].hex, s[2].hex, s[1].hex] : [s[6].hex, s[5].hex, s[3].hex, s[2].hex, s[1].hex]
    }

    @ViewBuilder private func draw(_ l: Light, _ index: Int) -> some View {
        let pace = 0.85 / max(style.tPace, 0.05)
        let phase = time * 2 * .pi / (l.period * pace) + l.phase
        let jitter = still ? 0 : CGFloat(style.tJitter) * 6 * CGFloat(sin(time * 3.1 + Double(index) * 5) + sin(time * 4.7 + Double(index) * 2))
        let x = still ? 0 : l.sway.width * CGFloat(style.tSway) * CGFloat(sin(phase) + 0.25 * sin(phase * 2.3 + 1)) + jitter
        let y = still ? 0 : l.sway.height * CGFloat(style.tSway) * CGFloat(sin(phase * 1.7 + 2)) + jitter * 0.4
        let morph = still ? 1 : 1 + CGFloat(style.tMorph) * CGFloat(sin(phase * 0.8 + 1))
        let growth = CGFloat(style.tGrowth)
        Group {
            if let hue = l.warm {
                Image(uiImage: RListeningGlowSprite.warm(hue: hue, sharpness: style.tSoftness, wells: wells(l)))
                    .resizable()
                    .frame(width: l.size.width, height: l.size.height)
                    .blendMode(RListeningGlowSprite.blendMode(style.blend))
            } else {
                Image(uiImage: RListeningGlowSprite.orb)
                    .resizable()
                    .foregroundStyle(blueTint(deep: l.deep))
                    .frame(width: l.size.width, height: l.size.height)
            }
        }
        .scaleEffect(x: (1 + (mix(0.94, 1.05) - 1) * growth) * morph, y: (1 + (mix(0.8, 1.24) - 1) * growth) * (2 - morph))
        .opacity(mix(l.dim, l.bright) * (l.warm == nil ? CGFloat(style.tBlue) : CGFloat(style.tWarmOpacity * min(style.heatMap * 1.5, 1))))
        .offset(x: l.home.x * box.width / 302 + x, y: l.home.y + y)
    }

    private func blueTint(deep: Bool) -> Color {
        if style.tAppBlues {
            return deep ? RColor.voiceGlowUnder : RColor.voiceGlowPool
        }
        let hex = deep ? style.stops.first?.hex : style.stops.dropFirst().first?.hex
        return RListeningGlowSprite.color(hex ?? "2F78B5").opacity(0.45)
    }

    var body: some View {
        let blue = blues
        let warm = warms
        let pad = RListeningGlowSprite.haloPad(10)
        ZStack {
            Image(uiImage: RListeningGlowSprite.halo(box: box, sigma: 10))
                .resizable()
                .foregroundStyle(blueTint(deep: true))
                .frame(width: box.width + pad * 2, height: box.height + pad * 2) // literal-ok: the halo's pad
                .scaleEffect(x: Self.haloStretch(mix(0, 6), over: box.width), y: Self.haloStretch(mix(0, 8), over: box.height))
                .opacity(mix(0.5, 1) * CGFloat(style.tHalo))
            if !style.tWarmOnTop {
                ForEach(warm.indices, id: \.self) { draw(warm[$0], $0 + 10) }
            }
            ForEach(blue.indices, id: \.self) { draw(blue[$0], $0) }
            if style.tWarmOnTop {
                ForEach(warm.indices, id: \.self) { draw(warm[$0], $0 + 10) }
            }
        }
        .frame(width: box.width, height: box.height)
    }
}

// MARK: The glow, the shadow, the glass and the rim

/// The lights with their grain, lifted, saturated and brightened (the lab's `target(size:)`).
struct RListeningGlowField: View {
    let style: RListeningGlowStyle
    let pill: CGSize
    let light: CGFloat
    let time: Double
    let still: Bool

    var body: some View {
        RListeningGlowLights(style: style, box: pill, light: light, time: time, still: still)
            .overlay {
                Image(uiImage: RListeningGlowSprite.grain(scale: style.grainScale))
                    .resizable(resizingMode: .tile)
                    .blendMode(.overlay)
                    .opacity(style.grain)
                    .frame(width: pill.width + 160, height: pill.height + 120) // literal-ok: the lab's grain reach
                    .mask(Image(uiImage: RListeningGlowSprite.orb).resizable())
                    .allowsHitTesting(false)
            }
            .offset(y: style.glowOffsetY + 18) // the heat engine's default lift (−18) is the target's zero
            .saturation(style.saturation)
            .brightness(style.brightness)
            .opacity(style.glowOpacity)
    }
}

/// Behind the composer: the soft shadow under the pill, then the glow, centred on the pill.
struct RListeningGlowBackdrop: View {
    let style: RListeningGlowStyle
    let pill: CGSize
    let light: CGFloat
    let time: Double
    let still: Bool

    var body: some View {
        ZStack {
            if style.shadow > 0 {
                RListeningGlowRimShape(amount: 0, phase: 0).fill(Color.black.opacity(style.shadow)) // literal-ok: his shadow, F257
                    .frame(width: pill.width * 0.92, height: pill.height * 0.7) // literal-ok: the lab's shadow shape
                    .blur(radius: style.shadowRadius)
                    .offset(y: pill.height * 0.35)
            }
            RListeningGlowField(style: style, pill: pill, light: light, time: time, still: still)
        }
        .frame(width: pill.width, height: pill.height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Over the composer: a little of the glow tinted through the pill (soft light, the words stay legible),
/// and the rim.
struct RListeningGlowGlass: View {
    let style: RListeningGlowStyle
    let pill: CGSize
    let light: CGFloat
    let heat: Double
    let time: Double
    let still: Bool

    /// Fully opaque glass lets none of the glow through, so the second field is not drawn at all.
    static func showsField(_ style: RListeningGlowStyle) -> Bool {
        style.glass < 1
    }

    var body: some View {
        ZStack {
            if Self.showsField(style) {
                RListeningGlowField(style: style, pill: pill, light: light, time: time, still: still)
                    .frame(width: pill.width, height: pill.height)
                    .mask(RListeningGlowRimShape(amount: 0, phase: 0))
                    .blendMode(.softLight)
                    .opacity(1 - style.glass)
            }
            if style.rim {
                rim
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private var rim: some View {
        let shape = RListeningGlowRimShape(
            amount: still ? 0 : style.rimWobble * (0.6 + 0.4 * heat),
            phase: still ? 0 : time * style.rimWobbleSpeed * 4
        )
        let lights = AngularGradient(
            stops: [
                .init(color: RListeningGlowSprite.color("E7A51E"), location: 0),
                .init(color: RListeningGlowSprite.color("2F9BE0"), location: 0.14),
                .init(color: RListeningGlowSprite.color("2F9BE0"), location: 0.36),
                .init(color: RListeningGlowSprite.color("D9725F"), location: 0.5),
                .init(color: RListeningGlowSprite.color("B0647A"), location: 0.64),
                .init(color: RListeningGlowSprite.color("6A5A86"), location: 0.72),
                .init(color: RListeningGlowSprite.color("E58E35"), location: 0.86),
                .init(color: RListeningGlowSprite.color("E7A51E"), location: 1),
            ],
            center: .center
        )
        let paint: AnyShapeStyle = style.rimColourMode == 1 ? AnyShapeStyle(lights) : AnyShapeStyle(RListeningGlowSprite.color(style.rimHex))
        return ZStack {
            if style.rimGlow {
                shape.stroke(paint, lineWidth: style.rimWidth * 4)
                    .blur(radius: 3)
                    .opacity(style.rimOpacity * 0.45)
            }
            shape.stroke(paint, lineWidth: style.rimWidth)
                .opacity(style.rimOpacity)
        }
    }
}

/// The composer's outline, which the glow, its mask, its shadow and the rim all follow: a continuous (squircle)
/// corner of `radius.composer`, never more than half the height (founder 9 Dec: "the iphone squircle feeling").
/// The lab's liquid border (F252) can still wobble it gently along its perimeter; the app's styles never do.
struct RListeningGlowRimShape: Shape {
    var amount: Double
    var phase: Double

    /// The corner for a box this tall.
    static func radius(for rect: CGRect) -> CGFloat {
        min(RDimension.radiusComposer, rect.height / 2)
    }

    /// The still outline, as the composer draws it.
    static func outline(in rect: CGRect) -> CGPath {
        RShape.rect(radius(for: rect)).path(in: rect).cgPath
    }

    func path(in rect: CGRect) -> Path {
        guard amount != 0 else {
            return Path(Self.outline(in: rect))
        }
        let r = rect.height / 2
        let straight = max(rect.width - 2 * r, 0)
        let perimeter = 2 * straight + 2 * .pi * r
        let samples = 160
        var path = Path()
        for i in 0 ... samples {
            let s = Double(i) / Double(samples) * perimeter
            var (p, n) = Self.point(s, rect: rect, r: r, straight: straight)
            let u = s / perimeter * 2 * .pi
            let w = amount * (sin(u * 5 + phase) * 0.6 + sin(u * 9 - phase * 1.4) * 0.4)
            p.x += n.dx * w
            p.y += n.dy * w
            if i == 0 {
                path.move(to: p)
            } else {
                path.addLine(to: p)
            }
        }
        path.closeSubpath()
        return path
    }

    /// The point `s` along the pill's outline, and its outward normal.
    private static func point(_ s: Double, rect: CGRect, r: CGFloat, straight: CGFloat) -> (CGPoint, CGVector) {
        if s < straight {
            return (CGPoint(x: rect.minX + r + s, y: rect.minY), CGVector(dx: 0, dy: -1))
        } else if s < straight + .pi * r {
            let a = -.pi / 2 + (s - straight) / r
            return (CGPoint(x: rect.maxX - r + r * cos(a), y: rect.midY + r * sin(a)), CGVector(dx: cos(a), dy: sin(a)))
        } else if s < 2 * straight + .pi * r {
            return (CGPoint(x: rect.maxX - r - (s - straight - .pi * r), y: rect.maxY), CGVector(dx: 0, dy: 1))
        }
        let a = .pi / 2 + (s - 2 * straight - .pi * r) / r
        return (CGPoint(x: rect.minX + r + r * cos(a), y: rect.midY + r * sin(a)), CGVector(dx: cos(a), dy: sin(a)))
    }
}
