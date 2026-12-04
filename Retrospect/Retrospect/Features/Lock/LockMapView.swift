//
//  LockMapView.swift
//  F570 (the Face ID lock, B1 · glide): the You map on the lock page, asleep, stirring and coming at you. One UIView
//  of plain layers. A display link (80 to 120 Hz, asking for 120) asks `LockMapScript` for the moment's numbers,
//  `LockMapFrame` lays the map out, and the layers are moved inside one transaction with no implicit animation.
//  A frame runs no SwiftUI body, writes no observed state and allocates nothing; blur and shadow are baked into
//  the bitmaps (`LockMapSprites`). The link runs only while something moves: at rest the page costs nothing.
//
//  Paint order never changes: rings and lines, the inner orbs, the nearer outer orbs, the light, the etched centre,
//  the Face ID mark in it, and the name under the web (round 5, F627 and F638). Hidden from VoiceOver: the lock
//  page says what it is in words (the name included: the page's own element already says "retrospect is locked").
//
import SwiftUI
import UIKit

struct LockMapView: UIViewRepresentable {
    /// Where the lock is in its story.
    enum Moment: Equatable {
        /// Locked, nothing asked yet.
        case asleep
        /// Face ID (or the passcode page) is up. `creeps` is false when the system's page covers the map.
        case looking(creeps: Bool)
        /// Not passed, or the prompt was put away.
        case missed
        /// Yes.
        case opening
        /// Put back to rest while the app is away (r5.1 §6): in one frame, with nothing to animate.
        case reset
    }

    let moment: Moment
    /// The mark pressed into the centre: the way this phone asks (r5.2 §2.2.1).
    var mark = LockMarkKind.face
    /// A launch lands (the map fades in and drifts forward); a return finds the map already in place.
    var launch = false
    /// F614, the quick path: at yes the map dissolves where it is instead of travelling.
    var quick = false
    /// Yes has reached the map: the journal's words are released this many seconds from now.
    var opened: (Double) -> Void = { _ in }
    /// The last of the map has gone: the lock's window can go.
    var gone: () -> Void = {}

    func makeUIView(context: Context) -> LockMapLayerView {
        let view = LockMapLayerView(
            launch: launch,
            reduceMotion: context.environment.accessibilityReduceMotion,
            contrast: context.environment.colorSchemeContrast == .increased,
            mark: mark
        )
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: LockMapLayerView, context _: Context) {
        view.onOpened = opened
        view.onGone = gone
        view.quick = quick
        view.show(moment)
    }
}

final class LockMapLayerView: UIView {
    var onOpened: ((Double) -> Void)?
    var onGone: (() -> Void)?
    /// Read at yes (F614): the quick path's exit.
    var quick = false

    private var script: LockMapScript
    /// Increase Contrast: stronger rings and lines, the name printed with no press, the groove drawn deeper.
    /// Followed live: a change rebuilds the layout and both schemes' bitmaps.
    private var contrast: Bool
    /// The mark pressed into the centre (r5.2 §2.2.1).
    private let markKind: LockMarkKind
    private var moment = LockMapView.Moment.asleep
    private var layout: LockMapLayout?
    private var picture: LockMapFrame?
    private var sprites: LockMapSprites?
    /// r5.1 §5: both colour schemes' bitmaps, kept, so a light ↔ dark change mid-motion is a swap in one frame.
    private var spriteSets: [Bool: LockMapSprites] = [:]
    private var link: CADisplayLink?
    /// When the last of the map will have gone (set at yes), and whether the page has been told.
    private var goneAt: Double?
    private var toldGone = false

    private let rings = [CAShapeLayer(), CAShapeLayer()]
    /// Each line fades in over its first half (round 5): a gradient from clear at the centre's end.
    private let lines: [CAGradientLayer]
    /// The far part of a line that passes under another orb: the line is two bars with the orb's place left out.
    private let lineTails: [CAGradientLayer]
    private let orbs: [LockOrbLayers]
    private let light = CAGradientLayer()
    private let centre = LockCentreLayers()
    private let mark = LockMarkLayers()
    private let name = LockNameLayers()

    /// Under this a thing is not drawn at all (the film's own floor).
    private static let floor: Float = 0.003 // literal-ok: F570 B1 paint floor
    /// The light is rasterised at twice its resting size and scaled from there: it is a soft gradient.
    private static let lightDetail = 2.0 // literal-ok: F570 the light's bitmap
    /// The light: `orbWashCentre` to `orbWashEdge` at 62%, then clear (the privacy page's light).
    private static let lightEdge = 0.62 // literal-ok: Paper stop position

    /// `mark`: the way this phone asks, read once as the lock goes up (it does not change while the page is up).
    init(launch: Bool, reduceMotion: Bool, contrast: Bool, mark: LockMarkKind = .face) {
        script = LockMapScript(at: CACurrentMediaTime(), launch: launch, reduceMotion: reduceMotion)
        self.contrast = contrast
        markKind = mark
        let count = LockMapSprites.orbCount
        lines = (0 ..< count).map { _ in CAGradientLayer() }
        lineTails = (0 ..< count).map { _ in CAGradientLayer() }
        orbs = (0 ..< count).map { _ in LockOrbLayers() }
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        // fixed paint order
        for ring in rings {
            ring.fillColor = nil
            ring.lineCap = .butt
            layer.addSublayer(ring)
        }
        for line in lines + lineTails {
            line.anchorPoint = CGPoint(x: 0, y: 0.5)
            line.startPoint = CGPoint(x: 0, y: 0.5)
            line.endPoint = CGPoint(x: 1, y: 0.5)
            line.isHidden = true
            layer.addSublayer(line)
        }
        for orb in orbs {
            layer.addSublayer(orb.container)
        }
        light.type = .radial
        light.startPoint = CGPoint(x: 0.5, y: 0.5)
        light.endPoint = CGPoint(x: 1, y: 1)
        light.locations = [0, NSNumber(value: Self.lightEdge), 1]
        layer.addSublayer(light)
        layer.addSublayer(centre.container)
        layer.addSublayer(self.mark.container)
        layer.addSublayer(name.container)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: LockMapLayerView, _: UITraitCollection) in
            view.restyle()
        }
        registerForTraitChanges([UITraitAccessibilityContrast.self]) { (view: LockMapLayerView, _: UITraitCollection) in
            view.contrastChanged()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("LockMapLayerView is built in code")
    }

    // MARK: - The story

    /// Moves the story on. Each moment re-aims the springs from where they are.
    func show(_ moment: LockMapView.Moment) {
        guard moment != self.moment else { return }
        self.moment = moment
        if moment == .opening {
            // every bitmap is there before the camera moves (they usually are; a yes inside the first few turns)
            sprites?.finishNow()
        }
        let now = CACurrentMediaTime()
        switch moment {
        case .asleep:
            return
        case let .looking(creeps):
            script.scan(at: now, creeps: creeps)
        case .missed:
            script.miss(at: now)
        case .opening:
            script.yes(at: now, quick: quick)
            goneAt = script.goneAt
            if let words = script.wordsReleaseAt {
                onOpened?(words - now)
            }
        case .reset:
            script.rest()
            stop()
            draw(at: now)
            return
        }
        run()
    }

    // MARK: - The clock

    private func run() {
        guard link == nil, window != nil else { return }
        let link = CADisplayLink(target: LockLinkTarget(self), selector: #selector(LockLinkTarget.tick(_:)))
        link.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120) // literal-ok: ProMotion range
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    private func stop() {
        link?.invalidate()
        link = nil
    }

    /// One display frame, drawn for the moment it will be on glass.
    fileprivate func tick(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        draw(at: now)
        if let goneAt, now >= goneAt, !toldGone {
            toldGone = true
            onGone?()
        }
        if script.isAtRest(at: now), goneAt == nil || toldGone {
            stop()
            prepareOtherScheme()
        }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil {
            stop()
        } else if !script.isAtRest(at: CACurrentMediaTime()) || (goneAt != nil && !toldGone) {
            run()
        }
    }

    // MARK: - Layout

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0, layout?.size != bounds.size else { return }
        let layout = LockMapLayout(
            size: bounds.size, contrast: contrast, displayScale: Double(traitCollection.displayScale),
            pad: traitCollection.userInterfaceIdiom == .pad
        )
        self.layout = layout
        picture = LockMapFrame(layout: layout)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        place(layout)
        CATransaction.commit()
        if sprites == nil {
            restyle()
        } else {
            draw(at: CACurrentMediaTime())
        }
    }

    /// What does not change from frame to frame: the rings' arcs, each line's direction, the centre.
    private func place(_ layout: LockMapLayout) {
        let inner = Array(layout.orbs.prefix(LockMapSprites.innerCount))
        let outer = Array(layout.orbs.suffix(from: LockMapSprites.innerCount))
        for (ring, pair) in zip(rings, [(layout.innerRadius, inner), (layout.outerRadius, outer)]) {
            ring.position = layout.centre
            ring.path = Self.arcs(radius: pair.0, around: pair.1, clear: LockMapLayout.clearance * layout.unit)
        }
        for (index, orb) in layout.orbs.enumerated() {
            let turn = CGAffineTransform(rotationAngle: atan2(orb.direction.y, orb.direction.x))
            lines[index].setAffineTransform(turn)
            lineTails[index].setAffineTransform(turn)
        }
        let side = LockMapFrame.lightRest(layout) * Self.lightDetail
        light.bounds = CGRect(x: 0, y: 0, width: side, height: side)
        light.position = layout.centre
        centre.container.position = layout.centre
        mark.container.position = layout.centre
        name.place(axis: Double(layout.centre.x), baseline: layout.nameBaseline, pixel: layout.pixel)
    }

    /// A ring as arcs that stop short of each orb sitting on it (F508), so no hairline shows through the glass.
    private static func arcs(radius: Double, around orbs: [LockMapLayout.Orb], clear: Double) -> CGPath {
        let gaps = orbs.map { orb -> (from: Double, to: Double) in
            let angle = atan2(Double(orb.offset.y), Double(orb.offset.x))
            let half = asin(min(1, (orb.diameter / 2 + clear) / orb.distance))
            return (angle - half, angle + half)
        }
        .sorted { $0.from < $1.from }
        let path = UIBezierPath()
        for (index, gap) in gaps.enumerated() {
            let next = gaps[(index + 1) % gaps.count]
            let end = next.from + (index == gaps.count - 1 ? 2 * Double.pi : 0)
            path.move(to: CGPoint(x: radius * cos(gap.to), y: radius * sin(gap.to)))
            path.addArc(withCenter: .zero, radius: radius, startAngle: gap.to, endAngle: end, clockwise: true)
        }
        return path.cgPath
    }

    /// Colours and bitmaps for the appearance the page is in (light or dark), then the frame again.
    private func restyle() {
        let style = traitCollection
        func color(_ color: Color) -> CGColor {
            UIColor(color).resolvedColor(with: style).cgColor
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let edge = color(RColor.mapEdge)
        rings.forEach { $0.strokeColor = edge }
        let fade = [color(RColor.mapEdge.opacity(0)), edge]
        lines.forEach { $0.colors = fade }
        lineTails.forEach { $0.colors = fade }
        light.colors = [color(RColor.orbWashCentre), color(RColor.orbWashEdge), color(RColor.orbWashEdge.opacity(0))]
        centre.tint(
            washCentre: color(RColor.orbWashCentre), washEdge: color(RColor.orbWashEdge), clear: color(RColor.orbWashEdge.opacity(0)),
            spill: color(RColor.lockDiscSpill), spillClear: color(RColor.lockDiscSpill.opacity(0))
        )
        CATransaction.commit()
        // r5.1 §6: the other scheme's set is swapped in this frame; no spring or clock is touched. One still being
        // made finishes now, so no frame mixes the two schemes' bitmaps
        let dark = style.userInterfaceStyle == .dark
        let sprites = spriteSets[dark] ?? spriteSet(dark: dark, style: style)
        if self.sprites != nil {
            sprites.finishNow()
        }
        self.sprites = sprites
        takeSprites()
    }

    /// Increase Contrast turned on or off while the page is up: the layout and every bitmap are made again, at once,
    /// so no frame mixes the two. The springs and clocks are left as they are.
    private func contrastChanged() {
        let high = traitCollection.accessibilityContrast == .high
        guard high != contrast else { return }
        contrast = high
        spriteSets = [:]
        sprites = nil
        layout = nil
        setNeedsLayout()
        layoutIfNeeded()
        sprites?.finishNow()
    }

    /// r5.1 §5: once this scheme's set is whole and the map is still, the other scheme's set is made too, a turn
    /// at a time, so it is ready before the appearance can change (no rendering while the map moves).
    private func prepareOtherScheme() {
        guard spriteSets.count < 2, link == nil, goneAt == nil, sprites?.isComplete == true else { return }
        _ = spriteSet(dark: traitCollection.userInterfaceStyle != .dark, style: traitCollection)
    }

    /// One scheme's bitmaps, made a turn at a time; each batch reaches the layers only while it is the set in use.
    private func spriteSet(dark: Bool, style: UITraitCollection) -> LockMapSprites {
        let sprites = LockMapSprites(
            scheme: dark ? .dark : .light, displayScale: style.displayScale, contrast: contrast, mark: markKind
        )
        sprites.onMore = { [weak self, weak sprites] in
            guard let self, let sprites, self.sprites === sprites else { return }
            takeSprites()
        }
        spriteSets[dark] = sprites
        return sprites
    }

    /// Gives the layers the bitmaps rendered so far, and draws.
    private func takeSprites() {
        guard let sprites else { return }
        prepareOtherScheme()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (index, orb) in orbs.enumerated() {
            let far = index >= LockMapSprites.innerCount
            for level in 0 ..< LockMapSprites.levels {
                LockOrbLayers.set(orb.base[level], far ? sprites.farBase[level] : sprites.innerBase[level])
                LockOrbLayers.set(orb.wash[level], sprites.washes[index][level])
                LockOrbLayers.set(orb.rim[level], far ? sprites.farRim[level] : sprites.innerRim[level])
                LockOrbLayers.set(orb.shade[level], far ? sprites.farShade[level] : sprites.innerShade[level])
            }
        }
        for level in 0 ..< LockMapSprites.levels {
            LockOrbLayers.set(centre.disc[level], sprites.disc[level])
            LockOrbLayers.set(centre.shade[level], sprites.shade[level])
            name.levels[level].contents = sprites.name[level]?.image
        }
        LockOrbLayers.set(centre.castAwake, sprites.castAwake)
        LockOrbLayers.set(centre.castMissed, sprites.castMissed)
        LockOrbLayers.set(mark.groove, sprites.groove)
        LockOrbLayers.set(mark.light, sprites.light)
        CATransaction.commit()
        draw(at: CACurrentMediaTime())
    }

    // MARK: - A frame

    private func draw(at time: Double) {
        guard let layout else { return }
        picture?.update(script.sample(at: time), layout: layout)
        guard let picture else { return }
        let context = LockDrawContext(
            mapScale: LockMapLayout.mapScale * layout.unit, unit: layout.unit,
            softReady: sprites?.isComplete ?? false, waking: picture.sample.waking, dim: 1 - picture.awake
        )
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (ring, now) in zip(rings, picture.rings) {
            let opacity = Float(now.opacity)
            ring.isHidden = opacity <= Self.floor || now.scale <= 0
            guard !ring.isHidden else { continue }
            ring.opacity = opacity
            ring.setAffineTransform(CGAffineTransform(scaleX: now.scale, y: now.scale))
            // the layer is scaled, so its line is thinned by as much: one device pixel, grown by the root of the scale
            ring.lineWidth = now.lineWidth / now.scale
        }
        for index in orbs.indices {
            drawLine(index, picture.lines[index], along: layout.orbs[index].direction, unit: layout.unit)
            let far = index >= LockMapSprites.innerCount
            orbs[index].draw(picture.orbs[index], blurs: far ? LockMapSprites.farBlur : LockMapSprites.innerBlur, in: context)
        }
        let lightOpacity = Float(picture.light)
        light.isHidden = lightOpacity <= Self.floor
        if !light.isHidden {
            light.opacity = lightOpacity
            let scale = picture.selfScale / Self.lightDetail
            light.setAffineTransform(CGAffineTransform(scaleX: scale, y: scale))
        }
        centre.draw(picture, in: context)
        mark.draw(picture, in: context)
        name.draw(picture, in: context)
        CATransaction.commit()
    }

    /// A line is a rounded bar from the centre out towards its orb: only its place, length, width and where its
    /// fade ends change. Where it would pass under another orb it is two bars, with that orb's place (and 2.5 pt
    /// each side) left out (F508). Clear at the centre's end, full from half way (round 5).
    private func drawLine(_ index: Int, _ now: LockMapFrame.Line, along direction: CGPoint, unit: Double) {
        let opacity = Float(now.opacity)
        let width = now.width * unit
        let cut = now.gapTo > now.gapFrom
        let look = (width: width, opacity: opacity)
        drawBar(lines[index], (from: 0, to: cut ? now.gapFrom : now.length), of: now, along: direction, look: look)
        drawBar(lineTails[index], (from: now.gapTo, to: cut ? now.length : now.gapTo), of: now, along: direction, look: look)
    }

    /// One bar of a line, between two distances along it. Its round ends reach half a width past each end, as a
    /// round-capped stroke does, except at a cut, which stays the full gap clear of the orb.
    private func drawBar(
        _ bar: CAGradientLayer, _ span: (from: Double, to: Double), of line: LockMapFrame.Line, along direction: CGPoint,
        look: (width: Double, opacity: Float)
    ) {
        let (from, to) = span
        let (width, opacity) = look
        bar.isHidden = opacity <= Self.floor || to <= from
        guard !bar.isHidden else { return }
        // the caps: outwards at the line's own two ends, inside the bar at a cut
        let before = from <= 0 ? width / 2 : 0
        let after = to >= line.length ? width / 2 : 0
        bar.opacity = opacity
        bar.position = CGPoint(x: line.start.x + direction.x * (from - before), y: line.start.y + direction.y * (from - before))
        let length = to - from + before + after
        bar.bounds = CGRect(x: 0, y: 0, width: length, height: width)
        bar.cornerRadius = width / 2
        // the line's own gradient, from its start (clear) to half way (full), in this bar's unit space
        let origin = from - before
        bar.startPoint = CGPoint(x: -origin / length, y: 0.5)
        bar.endPoint = CGPoint(x: (line.length / 2 - origin) / length, y: 0.5)
    }
}

/// The display link's target: the link holds its target strongly, so it holds this and not the view.
@MainActor
private final class LockLinkTarget: NSObject {
    private weak var view: LockMapLayerView?

    init(_ view: LockMapLayerView) {
        self.view = view
    }

    @objc func tick(_ link: CADisplayLink) {
        guard let view else {
            link.invalidate()
            return
        }
        view.tick(link)
    }
}
