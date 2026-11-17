//
//  RBlurSteps.swift
//  The progressive blur's build (docs/design/progressive-blur.md, "How it's built"): Apple's
//  thinnest material in five steps per edge. Each step is one UIVisualEffectView laid out larger
//  than its place and drawn back down with a plain transform, which shrinks its blur on screen by
//  the same share; each fades in through the effect view's own mask (a mask on any view above an
//  effect view switches the blur off). The steps overlap towards the outer edge, so the blur adds
//  up there. Public materials, with F286's guarded saturation exception below. The private
//  variable-blur filter stays banned.
//
//  If a future iOS stops shrinking the blur with the transform, every step draws the plain
//  material and the edge becomes a soft fade into one blur: plainer, never broken.
//
import SwiftUI
import UIKit

/// The numbers behind one edge's steps. Pure, so tests pin the count, the scales and the layout.
struct RBlurSteps: Equatable, Sendable {
    struct Step: Equatable, Sendable {
        /// The share of its size the material is drawn at; its blur shrinks by the same share.
        var scale: CGFloat
        /// Where the step starts, as a share of the blur zone from its inner side.
        var start: CGFloat
        /// Where its fade-in is over, on the same measure.
        var solid: CGFloat

        /// Where the fade-in is over, as a share of the step's own length.
        var feather: CGFloat {
            start < 1 ? min(max((solid - start) / (1 - start), 0), 1) : 1
        }
    }

    let steps: [Step]

    /// `blur.steps.scale1…5`: the founder's pick, tuned at `blur.tab.max`.
    static let tunedScales: [CGFloat] = [
        RNumber.blurStepsScale1,
        RNumber.blurStepsScale2,
        RNumber.blurStepsScale3,
        RNumber.blurStepsScale4,
        RNumber.blurStepsScale5,
    ].map { CGFloat($0) }

    /// The steps for an edge whose strongest blur is `maxRadius`: the tuned scales, lighter in
    /// proportion for a lighter edge. No blur asked for, no steps.
    init(maxRadius: CGFloat) {
        guard maxRadius.isFinite, maxRadius > 0 else {
            steps = []
            return
        }
        let strength = maxRadius / RDimension.blurTabMax
        let count = CGFloat(Self.tunedScales.count)
        // each step fades in over `feather` spacings, and the last is solid exactly at the zone's end
        let feather = max(CGFloat(RNumber.blurStepsFeather), 1)
        let spacing = 1 / (count + feather - 1)
        steps = Self.tunedScales.enumerated().map { index, tuned in
            Step(
                scale: Self.scale(tuned * strength),
                start: CGFloat(index) * spacing,
                solid: min(1, (CGFloat(index) + feather) * spacing)
            )
        }
    }

    /// A drawable scale: never smaller than the lightest tuned step (the smallest one proven on a
    /// phone), never larger than full size. Anything unusable is full size: the plain material.
    static func scale(_ asked: CGFloat) -> CGFloat {
        guard asked.isFinite, let floor = tunedScales.first else { return 1 }
        return min(max(asked, floor), 1)
    }

    /// Each step's frame in a band of `size`. The blur zone is the inner `zone` share of the band;
    /// every step runs from its start to just past the zone's end (`blur.steps.overscan`), where
    /// the colour is already solid, so no step ends in sight.
    /// `through`: the colour never turns solid, so every step runs on to the band's outer end.
    func frames(in size: CGSize, edge: VerticalEdge, zone: CGFloat, through: Bool = false) -> [CGRect] {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0, zone.isFinite else {
            return steps.map { _ in .zero }
        }
        let share = min(max(zone, 0), 1)
        let length = min(size.height, size.height * share + RDimension.blurStepsOverscan)
        let end = through ? size.height : length
        return steps.map { step in
            let near = step.start * length
            let height = end - near
            return CGRect(
                x: 0,
                y: edge == .bottom ? near : size.height - end,
                width: size.width,
                height: height
            )
        }
    }

    /// Where each step's fade-in is over, as a share of its own frame from `frames(...)`.
    func feathers(in size: CGSize, zone: CGFloat, through: Bool = false) -> [CGFloat] {
        let frames = frames(in: size, edge: .bottom, zone: zone, through: through)
        let share = min(max(zone.isFinite ? zone : 0, 0), 1)
        let length = min(size.height, size.height * share + RDimension.blurStepsOverscan)
        return zip(steps, frames).map { step, frame in
            frame.height > 0 ? min(max((step.solid - step.start) * length / frame.height, 0), 1) : 1
        }
    }

    /// How far a scroll has travelled for a top edge's wake, held to `blur.steps.wake` so the value
    /// stops changing once the edge is awake.
    static func travel(offset: CGFloat) -> CGFloat {
        guard !offset.isNaN else { return 0 }
        return min(max(offset, 0), RDimension.blurStepsWake)
    }

    /// 0 at rest to 1 awake, in step with the scroll: the edge grows as fast as the page moves
    /// under it, like the thing it is tied to.
    static func wake(travel: CGFloat) -> CGFloat {
        min(max((travel.isNaN ? 0 : travel) / RDimension.blurStepsWake, 0), 1)
    }

    /// Smoothstep: 0 to 1, flat at both ends.
    static func ease(_ share: CGFloat) -> CGFloat {
        let t = min(max(share.isNaN ? 0 : share, 0), 1)
        return t * t * (3 - 2 * t) // literal-ok: smoothstep
    }
}

/// One edge's steps. The stack is built once per edge and strength; switching the blur off only
/// clears each step's effect, so nothing is rebuilt as a band activates.
final class RStepBlurView: UIView {
    private(set) var stepViews: [RBlurStepView] = []
    private let stack = UIView()
    private var steps = RBlurSteps(maxRadius: 0)
    private var edge: VerticalEdge = .bottom
    private var maxRadius: CGFloat = 0
    private var zone: CGFloat = 1
    private var active = false
    private var through = false
    private var configured = false

    /// How far the steps sit out past the band's outer edge, in points: a top edge asleep is slid
    /// out in full and slides in as it wakes. The band clips them.
    var slide: CGFloat = 0 {
        didSet {
            if slide != oldValue {
                placeStack()
            }
        }
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        clipsToBounds = true
        stack.isUserInteractionEnabled = false
        addSubview(stack)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("RStepBlurView is built in code")
    }

    func configure(edge: VerticalEdge, maxRadius: CGFloat, zone: CGFloat, active: Bool, through: Bool = false) {
        if through != self.through {
            self.through = through
            setNeedsLayout()
        }
        if !configured || edge != self.edge || maxRadius != self.maxRadius {
            configured = true
            self.edge = edge
            self.maxRadius = maxRadius
            rebuild()
        }
        if zone != self.zone {
            self.zone = zone
            setNeedsLayout()
        }
        if active != self.active {
            self.active = active
            stepViews.forEach { $0.blurs = active }
        }
    }

    private func rebuild() {
        stepViews.forEach { $0.removeFromSuperview() }
        steps = RBlurSteps(maxRadius: maxRadius)
        stepViews = steps.steps.map { step in
            let view = RBlurStepView(scale: step.scale, edge: edge, feather: step.feather)
            view.blurs = active
            stack.addSubview(view)
            return view
        }
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeStack()
        let frames = steps.frames(in: bounds.size, edge: edge, zone: zone, through: through)
        let feathers = steps.feathers(in: bounds.size, zone: zone, through: through)
        for (index, view) in stepViews.enumerated() {
            view.feather = feathers[index]
            if view.frame != frames[index] {
                view.frame = frames[index]
            }
        }
    }

    private func placeStack() {
        let offset = slide.isFinite ? max(slide, 0) : 0
        stack.frame = bounds.offsetBy(dx: 0, dy: edge == .top ? -offset : offset)
    }
}

/// One step: the material, drawn smaller, fading in.
final class RBlurStepView: UIView {
    let effectView: UIVisualEffectView = RPlainBlurView(effect: nil)
    let scale: CGFloat
    private let featherView: RBlurFeatherView
    /// Where the fade-in is over, as a share of this step's length.
    var feather: CGFloat {
        didSet {
            if abs(feather - oldValue) > 0.0001 { // literal-ok: float noise
                featherView.solidAt = feather
                effectView.mask = nil
                effectView.mask = featherView
            }
        }
    }

    var blurs = false {
        didSet {
            if blurs != oldValue {
                apply()
            }
        }
    }

    init(scale: CGFloat, edge: VerticalEdge, feather: CGFloat) {
        self.scale = RBlurSteps.scale(scale)
        self.feather = feather
        featherView = RBlurFeatherView(edge: edge, solidAt: feather)
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        addSubview(effectView)
        effectView.mask = featherView
        // light and dark are made of different materials
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RBlurStepView, _: UITraitCollection) in
            view.apply()
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("RBlurStepView is built in code")
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Laid out 1/scale times its place and drawn back down: the blur on screen shrinks by `scale`.
        let inner = CGRect(x: 0, y: 0, width: bounds.width / scale, height: bounds.height / scale)
        effectView.transform = .identity
        effectView.bounds = inner
        effectView.center = CGPoint(x: bounds.midX, y: bounds.midY)
        effectView.transform = CGAffineTransform(scaleX: scale, y: scale)
        if featherView.frame != inner {
            // UIKit keeps its own copy of a mask view: size the original, then set it again.
            featherView.frame = inner
            effectView.mask = nil
            effectView.mask = featherView
        }
    }

    /// Which of Apple's materials a step is made of. Light: the thinnest system material, the one
    /// picked on the phone. Dark: that material lifts dark colours towards grey (17 became 41 on
    /// the canvas: a clear grey stripe above the mini-player), and nothing public switches that off,
    /// so dark uses the older dark blur, which only blurs once its plate is cleared and its
    /// saturation boost set to 1 (RPlainBlurView, F241). Both are drawn neutral when the guarded
    /// saturation input is available (F286); otherwise they keep the plain material.
    static func material(for style: UIUserInterfaceStyle) -> UIBlurEffect.Style {
        style == .dark ? .dark : .systemUltraThinMaterialLight
    }

    private func apply() {
        effectView.effect = blurs ? UIBlurEffect(style: Self.material(for: traitCollection.userInterfaceStyle)) : nil
        setNeedsLayout()
    }
}

/// A neutral material when supported: what passes under it keeps its hue and saturation, only
/// softened (F241). Two things in a material change colour, and both are taken out:
/// - its colour plates sit above its backdrop and would turn the edge grey (a clear grey stripe in
///   dark), so they are cleared;
/// - its backdrop boosts saturation (about 1.8 times). Five steps stack, each boosting what the one
///   below already boosted, so warm artwork turned red-brown and orange under the edge. The boost is
///   set to 1: no change.
/// The material puts both back whenever it rebuilds itself (a new effect, light to dark), so they
/// are taken out again each time it does. F286 keeps the saturation-to-1 tweak for TestFlight,
/// guarded by metadata, an Objective-C exception boundary and a verified read-back before plates
/// are cleared. Missing or unexpected input leaves the plain material. Re-decide before App Store.
final class RPlainBlurView: UIVisualEffectView {
    /// The backdrop filter that boosts saturation, and its strength; 1 changes nothing.
    static let saturateFilter = "colorSaturate" // literal-ok: the system filter's name
    static let saturateAmount = "inputAmount" // literal-ok: the system filter's key

    override init(effect: UIVisualEffect?) {
        super.init(effect: effect)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: RPlainBlurView, _: UITraitCollection) in
            view.neutralise()
            // the material restyles itself after this call returns: clear once more behind it
            DispatchQueue.main.async { [weak view] in view?.neutralise() }
        }
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("RPlainBlurView is built in code")
    }

    override var effect: UIVisualEffect? {
        didSet { neutralise() }
    }

    override func didAddSubview(_ subview: UIView) {
        super.didAddSubview(subview)
        neutralise()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        neutralise()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        neutralise()
    }

    /// F286: clear plates only after an exception-safe, verified saturation change, or once only the blur is left.
    func neutralise() {
        guard let backdrop = subviews.first?.layer else { return }
        Self.neutralise(self, backdrop: backdrop)
        // F301 (founder, 16 Nov: "the discoloration at the bottom"), and F349 for dark ("weird artifacting ... at the
        // top and the bottom of the transition point in the dark mode"): on his phone the dark material's own
        // luminance filters turned the warm canvas (22, 19, 18) into a neutral grey band (21, 21, 19) with a lighter
        // stripe (24, 24, 22) where it fades in, ending in a hard step above the box and under the brief. Dark now
        // keeps only the blur too, as light does: the edge softens what passes under it and changes no colour (F241),
        // and the fade is the canvas ramp drawn over it. The dark canvas itself is untouched (F172).
        //
        // F381 (founder, 16 Nov: "it whites out the gray in whatever area ... and it gets clipped when you slide on
        // pages"): keeping only the blur took the saturation filter away, and the plates were cleared only while that
        // filter could be verified. UIKit adds the backdrop first and the plate after it, so the dark plate (grey
        // 0.11 at 0.73) arrived after the filter was gone and was never cleared: a lighter neutral wash over the
        // canvas (21 became 26) wherever the canvas ramp over it is thin, cut square at a page's seam. A backdrop
        // that only blurs has no boost left, so its plates are cleared on that ground too.
        if Self.keepOnlyBlur(backdrop) {
            Self.clear(Array(subviews.dropFirst()))
        }
    }

    /// Takes the colour out of a material's plates.
    static func clear(_ plates: [UIView]) {
        for subview in plates where subview.backgroundColor != .clear {
            subview.backgroundColor = .clear
        }
    }

    /// The backdrop filter that blurs.
    static let blurFilter = "gaussianBlur" // literal-ok: the system filter's name

    /// F301: on a material built from backdrop filters alone (no plates to clear), the grey comes from the
    /// filters beside the blur: a luminance curve and a brightness shift turned the plain canvas into a flat grey
    /// band above the tabs, on every page. Only the blur is kept, so the edge softens what passes under it and
    /// changes no colour (F241); the fade itself is the canvas ramp drawn over it. Guarded like the saturation
    /// change: every filter must name itself and one must be the blur, or the material is left as it is.
    @discardableResult
    static func keepOnlyBlur(_ backdrop: CALayer) -> Bool {
        var kept = false
        let completed = RObjCTry.tryBlock {
            let name = NSSelectorFromString("name")
            let filters = backdrop.filters ?? []
            let named: [(filter: Any, name: String)] = filters.compactMap { filter in
                guard let object = filter as? NSObject, object.responds(to: name),
                      let name = object.value(forKey: "name") as? String else { return nil } // literal-ok: the filter's key
                return (filter, name)
            }
            guard named.count == filters.count, named.contains(where: { $0.name == blurFilter }) else { return }
            if named.count > 1 {
                backdrop.filters = named.filter { $0.name == blurFilter }.map(\.filter)
            }
            kept = true
        }
        return completed && kept
    }

    /// Shared with fallback tests, which keep synthetic filters away from UIKit's compositor.
    static func neutralise(_ view: UIVisualEffectView, backdrop: CALayer) {
        neutralise(plates: { Array(view.subviews.dropFirst()) }, backdrop: backdrop)
    }

    /// The production guard and clear loop, also checked with detached plates outside UIKit's compositor.
    static func neutralise(plates: () -> [UIView], backdrop: CALayer) {
        guard neutraliseSaturation(backdrop) else { return }
        clear(plates())
    }

    /// Whether the backdrop supports neutral saturation, so its material's plates can be cleared.
    static func neutraliseSaturation(_ backdrop: CALayer) -> Bool {
        var verified = false
        let completed = RObjCTry.tryBlock {
            guard let amount = saturationInput(backdrop) else { return }
            let path = "filters.\(saturateFilter).\(saturateAmount)"
            if amount != 1 {
                backdrop.setValue(1.0, forKeyPath: path)
            }
            guard let readBack = backdrop.value(forKeyPath: path) as? NSNumber,
                  readBack.doubleValue == 1 else { return }
            verified = true
        }
        return completed && verified
    }

    /// Call only inside RObjCTry: metadata cannot guarantee that a private KVC accessor will not raise.
    private static func saturationInput(_ layer: CALayer) -> Double? {
        let name = NSSelectorFromString("name")
        let inputKeys = NSSelectorFromString("inputKeys")
        var saturation: Double?
        for case let filter as NSObject in layer.filters ?? [] {
            guard filter.responds(to: name),
                  filter.value(forKey: "name") as? String == saturateFilter else { continue } // literal-ok: the filter's key
            guard saturation == nil, // an ambiguous filter name cannot safely address the layer's key path
                  filter.responds(to: inputKeys),
                  let keys = filter.value(forKey: "inputKeys") as? [String], // literal-ok: the filter's input metadata
                  keys.contains(saturateAmount),
                  let amount = filter.value(forKey: saturateAmount) as? NSNumber,
                  amount.doubleValue.isFinite else { return nil }
            saturation = amount.doubleValue
        }
        return saturation
    }

    /// The names of a backdrop's filters, read only where a filter has one.
    static func filterNames(_ layer: CALayer) -> [String] {
        var names: [String] = []
        let completed = RObjCTry.tryBlock {
            let name = NSSelectorFromString("name")
            names = (layer.filters ?? []).compactMap { filter in
                guard let filter = filter as? NSObject, filter.responds(to: name) else { return nil }
                return filter.value(forKey: "name") as? String // literal-ok: the filter's key
            }
        }
        return completed ? names : []
    }

    /// The validated saturation: 1 changes nothing; nil when the filter or its input is unsupported.
    var saturation: Double? {
        guard let backdrop = subviews.first?.layer else { return nil }
        var amount: Double?
        let completed = RObjCTry.tryBlock { amount = Self.saturationInput(backdrop) }
        return completed ? amount : nil
    }
}

/// A step's fade-in, for `UIVisualEffectView.mask`: clear at the step's inner side, eased to
/// solid by `solidAt` (a share of its length), solid from there to its outer side.
final class RBlurFeatherView: UIView {
    /// Samples along the ease: enough that no stair shows across a 140pt band.
    private static let samples = 12 // literal-ok: mask resolution, not a size

    override static var layerClass: AnyClass {
        CAGradientLayer.self
    }

    private let edge: VerticalEdge
    var solidAt: CGFloat {
        didSet { draw() }
    }

    init(edge: VerticalEdge, solidAt: CGFloat) {
        self.edge = edge
        self.solidAt = solidAt
        super.init(frame: .zero)
        isUserInteractionEnabled = false
        draw()
    }

    private func draw() {
        guard let ramp = layer as? CAGradientLayer else { return }
        let end = min(max(solidAt.isFinite ? solidAt : 1, 0), 1)
        let eased = (0 ... Self.samples).map { CGFloat($0) / CGFloat(Self.samples) }
        ramp.colors = eased.map { UIColor.black.withAlphaComponent(RBlurSteps.ease($0)).cgColor } + [UIColor.black.cgColor]
        ramp.locations = eased.map { NSNumber(value: Double(end * $0)) } + [1]
        ramp.startPoint = CGPoint(x: 0.5, y: edge == .bottom ? 0 : 1)
        ramp.endPoint = CGPoint(x: 0.5, y: edge == .bottom ? 1 : 0)
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("RBlurFeatherView is built in code")
    }
}
