@testable import Retrospect
import SwiftUI
import Testing
import UIKit

/// The progressive blur's build (docs/design/progressive-blur.md; founder's pick F138): five
/// material steps per edge, each drawn smaller so it blurs less. These pin the count, the scales
/// and the layout, the colour-only fallback, and that a broken scale can only ever give a fade.
@MainActor
struct RBlurStepsTests {
    private static let band = CGSize(width: 402, height: RDimension.blurTabBlendRise)

    @Test("five steps at the picked scales, lightest first")
    func pickedScales() {
        let steps = RBlurSteps(maxRadius: RDimension.blurTabMax).steps
        #expect(steps.count == 5)
        #expect(steps.map(\.scale) == [0.08, 0.12, 0.18, 0.26, 0.36])
        #expect(RBlurSteps.tunedScales == [0.08, 0.12, 0.18, 0.26, 0.36])
    }

    @Test("each step starts further out than the last, fades in, and the last is solid at the zone's end")
    func ramp() throws {
        let steps = RBlurSteps(maxRadius: RDimension.blurTabMax).steps
        #expect(steps.first?.start == 0)
        for (earlier, later) in zip(steps, steps.dropFirst()) {
            #expect(later.start > earlier.start)
            #expect(later.scale > earlier.scale)
            #expect(abs((later.start - earlier.start) - (steps[1].start - steps[0].start)) < 0.0001, "evenly spaced")
        }
        for step in steps {
            #expect(step.solid > step.start, "no step starts with a line")
            #expect(step.feather > 0 && step.feather <= 1)
        }
        let last = try #require(steps.last)
        #expect(abs(last.solid - 1) < 0.0001)
        #expect(abs(last.feather - 1) < 0.0001)
    }

    @Test("a lighter edge keeps five steps, scaled down in proportion, never below the lightest proven step")
    func lighterEdges() {
        for radius in [RDimension.blurJournalTopMax, RDimension.blurDrawerFootMax] {
            let scales = RBlurSteps(maxRadius: radius).steps.map(\.scale)
            #expect(scales.count == 5)
            for (scale, tuned) in zip(scales, RBlurSteps.tunedScales) {
                #expect(scale >= 0.08)
                #expect(scale <= tuned)
                #expect(abs(scale - max(0.08, tuned * radius / RDimension.blurTabMax)) < 0.0001)
            }
        }
        #expect(RBlurSteps(maxRadius: 0).steps.isEmpty, "the transcript's styles ask for no blur")
    }

    @Test("a scale that can't be drawn becomes the plain material: a fade, never a break")
    func degradesToAFade() {
        #expect(RBlurSteps.scale(.nan) == 1)
        #expect(RBlurSteps.scale(.infinity) == 1)
        #expect(RBlurSteps.scale(0) == 0.08)
        #expect(RBlurSteps.scale(-1) == 0.08)
        #expect(RBlurSteps.scale(4) == 1)
        // drawn at full size the step is still laid out, masked and in place
        let step = RBlurStepView(scale: .nan, edge: .bottom, feather: 1)
        step.frame = CGRect(origin: .zero, size: Self.band)
        step.blurs = true
        step.layoutIfNeeded()
        #expect(step.scale == 1)
        #expect(step.effectView.frame == step.bounds)
        #expect(step.effectView.mask != nil)
        // no size, no zone: frames stay finite and empty
        let steps = RBlurSteps(maxRadius: RDimension.blurTabMax)
        for frame in steps.frames(in: .zero, edge: .top, zone: .nan) + steps.frames(in: Self.band, edge: .top, zone: .nan) {
            #expect(frame == .zero)
        }
    }

    @Test("the steps tile the blur zone: nested towards the outer edge, stopping just past where the colour is solid")
    func frames() {
        let steps = RBlurSteps(maxRadius: RDimension.blurTabMax)
        let bottom = steps.frames(in: Self.band, edge: .bottom, zone: 1)
        #expect(bottom.count == 5)
        #expect(bottom.first == CGRect(origin: .zero, size: Self.band))
        for (earlier, later) in zip(bottom, bottom.dropFirst()) {
            #expect(later.minY > earlier.minY)
            #expect(later.maxY == Self.band.height, "every step runs to the outer edge")
        }
        let top = steps.frames(in: Self.band, edge: .top, zone: 1)
        for (above, below) in zip(top, bottom) {
            #expect(above.minY == 0, "a top edge is the bottom edge turned over")
            #expect(above.height == below.height)
        }
        // the journal's band over its composer: the blur keeps to the part where content shows
        let tall = CGSize(width: Self.band.width, height: RDimension.blurTabBlendRise * 2)
        let half = steps.frames(in: tall, edge: .bottom, zone: 0.5)
        #expect(half.allSatisfy { $0.maxY == RDimension.blurTabBlendRise + RDimension.blurStepsOverscan })
    }

    @Test("the view holds five materials, each laid out larger and drawn back down by its scale")
    func layers() throws {
        let view = RStepBlurView(frame: CGRect(origin: .zero, size: Self.band))
        view.configure(edge: .bottom, maxRadius: RDimension.blurTabMax, zone: 1, active: true)
        view.layoutIfNeeded()
        #expect(view.stepViews.count == 5)
        let expected = RBlurSteps(maxRadius: RDimension.blurTabMax)
        let frames = expected.frames(in: Self.band, edge: .bottom, zone: 1)
        for (index, step) in view.stepViews.enumerated() {
            step.layoutIfNeeded()
            let scale = expected.steps[index].scale
            // a frame read back is rebuilt from the centre and the size, so compare to within a hair
            #expect(abs(step.frame.minY - frames[index].minY) < 0.01)
            #expect(abs(step.frame.height - frames[index].height) < 0.01)
            #expect(step.frame.width == frames[index].width)
            #expect(abs(step.effectView.transform.a - scale) < 0.0001)
            #expect(abs(step.effectView.transform.d - scale) < 0.0001)
            #expect(abs(step.effectView.bounds.width - frames[index].width / scale) < 0.01)
            #expect(abs(step.effectView.bounds.height - frames[index].height / scale) < 0.01)
            // on screen it fills its place exactly
            #expect(abs(step.effectView.frame.width - frames[index].width) < 0.01)
            #expect(abs(step.effectView.frame.height - frames[index].height) < 0.01)
            #expect(step.effectView.effect != nil)
            let mask = try #require(step.effectView.mask)
            #expect(abs(mask.bounds.width - step.effectView.bounds.width) < 0.01, "the fade-in is set on the effect view itself, at its own size")
        }
    }

    @Test("Reduce Transparency and an inactive band keep the views and drop every material")
    func colourOnly() {
        let view = RStepBlurView(frame: CGRect(origin: .zero, size: Self.band))
        view.configure(edge: .top, maxRadius: RDimension.blurJournalTopMax, zone: 1, active: true)
        view.layoutIfNeeded()
        let built = view.stepViews
        view.configure(edge: .top, maxRadius: RDimension.blurJournalTopMax, zone: 1, active: false)
        #expect(view.stepViews.count == 5)
        #expect(zip(view.stepViews, built).allSatisfy { $0 === $1 }, "nothing is rebuilt as a band switches off")
        #expect(view.stepViews.allSatisfy { $0.effectView.effect == nil })
        view.configure(edge: .top, maxRadius: RDimension.blurJournalTopMax, zone: 1, active: true)
        #expect(view.stepViews.allSatisfy { $0.effectView.effect != nil })
    }

    @Test("the blur covers the band up to where its colour turns solid")
    func zone() {
        #expect(RProgressiveBlurStyle.tabBarBlend.blurZone(in: RDimension.blurTabBlendRise) == 1)
        let inset = RDimension.sizeTouchTarget
        let covered = RProgressiveBlurStyle.tabBarBlend.coveringBottomInset(inset)
        let band = RDimension.blurTabBlendRise + inset
        #expect(abs(covered.blurZone(in: band) * band - RDimension.blurTabBlendRise) < 0.001)
        #expect(RProgressiveBlurStyle.drawerFoot.blurZone(in: RDimension.blurDrawerFootBand) == 1)
        #expect(RProgressiveBlurStyle.tabEdge.blurZone(in: RDimension.blurTabBand) == 1, "a ramp that never turns solid leaves the whole band")
        #expect(RProgressiveBlurStyle.pageTop(tint: nil).blurZone(in: RDimension.blurEdgeRamp) == 1)
    }

    @Test("a top edge is asleep at rest, grows with the scroll, is awake after 64 points, then holds still")
    func wake() {
        #expect(RDimension.blurStepsWake == 64)
        #expect(RBlurSteps.wake(travel: RBlurSteps.travel(offset: 0)) == 0)
        #expect(RBlurSteps.wake(travel: RBlurSteps.travel(offset: -40)) == 0, "a pull down never wakes it")
        #expect(RBlurSteps.wake(travel: RBlurSteps.travel(offset: 16)) == 0.25)
        #expect(RBlurSteps.wake(travel: RBlurSteps.travel(offset: 32)) == 0.5)
        #expect(RBlurSteps.wake(travel: RBlurSteps.travel(offset: 64)) == 1)
        #expect(RBlurSteps.travel(offset: 900) == RBlurSteps.travel(offset: 64), "past the wake nothing changes, so nothing re-renders")
        #expect(RBlurSteps.travel(offset: .nan) == 0)
        // asleep, the steps sit out past the band and the band clips them
        let view = RStepBlurView(frame: CGRect(origin: .zero, size: Self.band))
        view.configure(edge: .top, maxRadius: RDimension.blurJournalTopMax, zone: 1, active: true)
        view.slide = Self.band.height
        view.layoutIfNeeded()
        #expect(view.clipsToBounds)
        let stack = view.stepViews.first?.superview
        #expect(stack?.frame.maxY == 0)
        view.slide = 0
        #expect(stack?.frame == view.bounds)
    }

    @Test("a page's edge runs from the screen's edge to just past the chrome, ramps over 64 and then holds, never solid")
    func anchored() throws {
        #expect(RDimension.blurEdgeRamp == 64)
        // F241: barely visible at the status bar and behind the tabs, the bottom most of all; F276: never fully
        // solid at the very edge, very slightly see-through
        #expect(RNumber.blurEdgePeak == 0.92)
        #expect(RNumber.blurEdgePeakBottom == 0.94)
        #expect(RNumber.blurEdgePeakBottom < 1)
        // top: 62 of status bar and 60 of title above the scroll view
        let top = REdgeAnchor(outside: 122, inset: 0)
        #expect(top.height(.top) == 122 + RDimension.blurEdgeClearTop)
        #expect(top.offset == 122)
        let topStyle = top.style(from: .pageTop())
        let topTint = try #require(topStyle.tint)
        let height = top.height(.top)
        #expect(topStyle.band == height)
        #expect(topTint.endOpacity == RNumber.blurEdgePeakBottom, "F553: a page's plain top is as soft as the bottom")
        #expect(topTint.from.resolved(in: height) == 0, "clear where the first row rests")
        #expect(abs(topTint.solidFrom.resolved(in: height) * height - RDimension.blurEdgeRamp) < 0.001, "strongest 64 points in")
        #expect(abs(topStyle.blurZone(in: height) * height - RDimension.blurEdgeRamp) < 0.001, "the blur ramps over the same 64")
        // bottom: the mini-player's room inside the page, the tabs and the home bar outside it
        let bottom = REdgeAnchor(outside: 94, inset: 76)
        #expect(bottom.height(.bottom) == 94 + 76 + RDimension.blurEdgeClearBottom)
        #expect(bottom.offset == 170)
        #expect(REdgeAnchor(outside: -4, inset: 0).height(.top) == RDimension.blurEdgeClearTop, "never a negative reach")
        // a band shorter than the ramp is all ramp
        #expect(REdgeAnchor().style(from: .pageTop()).tint?.solidFrom.resolved(in: RDimension.blurEdgeClearTop) == 1)
        // never solid, so the steps run through to the screen's edge
        let steps = RBlurSteps(maxRadius: RDimension.blurTabMax)
        let size = CGSize(width: 402, height: height)
        let zone = topStyle.blurZone(in: height)
        for frame in steps.frames(in: size, edge: .top, zone: zone, through: true) {
            #expect(frame.minY == 0)
        }
        for (feather, frame) in zip(steps.feathers(in: size, zone: zone, through: true), steps.frames(in: size, edge: .top, zone: zone, through: true)) {
            #expect(feather > 0 && feather <= 1)
            #expect(
                feather * frame.height <= RDimension.blurEdgeRamp + RDimension.blurStepsOverscan + 0.001,
                "every step is at full strength by the end of the ramp"
            )
        }
    }

    @Test("light is the picked thin material; dark is the plain dark blur, which leaves no grey stripe")
    func materials() {
        #expect(RBlurStepView.material(for: .light) == .systemUltraThinMaterialLight)
        #expect(RBlurStepView.material(for: .unspecified) == .systemUltraThinMaterialLight)
        #expect(RBlurStepView.material(for: .dark) == .dark)
        // the dark blur's plate is cleared only when its saturation input is supported
        let view = RPlainBlurView(effect: UIBlurEffect(style: .dark))
        view.frame = CGRect(origin: .zero, size: Self.band)
        view.layoutIfNeeded()
        if view.saturation != nil {
            #expect(view.subviews.dropFirst().allSatisfy { $0.backgroundColor == .clear })
        }
    }

    @Test("supported materials only blur: no plate or saturation boost (F241, F286)")
    func neutralColour() {
        let window = UIWindow(frame: CGRect(origin: .zero, size: Self.band))
        for style in [UIUserInterfaceStyle.light, .dark] {
            window.overrideUserInterfaceStyle = style
            let view = RPlainBlurView(effect: UIBlurEffect(style: RBlurStepView.material(for: style)))
            view.frame = window.bounds
            window.addSubview(view)
            window.isHidden = false
            view.layoutIfNeeded()
            let backdrop = view.subviews.first?.layer
            let names = backdrop.map(RPlainBlurView.filterNames) ?? []
            #expect(names.contains { $0.lowercased().contains("blur") }, "the material still blurs (\(style.rawValue): \(names))")
            #expect(view.saturation == nil || view.saturation == 1, "no saturation boost (\(style.rawValue): \(names))")
            if view.saturation != nil {
                #expect(view.subviews.dropFirst().allSatisfy { $0.backgroundColor == .clear })
            }
            // a new effect brings the boost back; it is taken out again
            view.effect = UIBlurEffect(style: .dark)
            view.layoutIfNeeded()
            #expect(view.saturation == nil || view.saturation == 1)
            view.removeFromSuperview()
        }
        // the legacy dark blur boosts saturation; F286 permits an unsupported input to fall back
        let dark = RPlainBlurView(effect: UIBlurEffect(style: .dark))
        window.addSubview(dark)
        dark.frame = window.bounds
        dark.layoutIfNeeded()
        let names = dark.subviews.first.map { RPlainBlurView.filterNames($0.layer) } ?? []
        print("RPlainBlurView dark backdrop filters:", names, "saturation:", dark.saturation as Any)
        #expect(dark.saturation == nil || dark.saturation == 1, "a supported saturation input reads 1 (\(names))")
    }

    enum UnsupportedSaturation: CaseIterable, Sendable {
        case missingFilter, missingInputKeys, missingInput, unexpectedValue, nonFiniteValue, duplicateFilter
    }

    @Test("an unsupported saturation input leaves the backdrop untouched (F286)", arguments: UnsupportedSaturation.allCases)
    func saturationFallback(reason: UnsupportedSaturation) {
        let layer = BlurTestLayer()
        switch reason {
        case .missingFilter:
            layer.filters = []
        case .missingInputKeys:
            layer.filters = [BlurTestNamedFilter()]
        case .missingInput:
            layer.filters = [BlurTestFilter()]
        case .unexpectedValue:
            layer.filters = [BlurTestUnexpectedFilter()]
        case .nonFiniteValue:
            let filter = BlurTestSaturationFilter()
            filter.inputAmount = NSNumber(value: Double.nan)
            layer.filters = [filter]
        case .duplicateFilter:
            layer.filters = [BlurTestSaturationFilter(), BlurTestSaturationFilter()]
        }
        let filters = (layer.filters ?? []).compactMap { $0 as? BlurTestNamedFilter }
        let numericFilters = filters.compactMap { $0 as? BlurTestSaturationFilter }
        let writes = numericFilters.map(\.writes)
        let supported = RPlainBlurView.neutraliseSaturation(layer)

        #expect(!supported, "unsupported input must leave the material's plates untouched")
        #expect(layer.unvalidatedAccesses == 0, "no layer key path is read or written before validating the input")
        #expect(filters.allSatisfy { $0.unvalidatedAccesses == 0 }, "an absent input must never reach KVC")
        #expect(numericFilters.map(\.writes) == writes, "unexpected inputs must never be written")
    }

    @Test("an exposed numeric saturation input is still set to 1, only once (F286)")
    func guardedSaturation() {
        let layer = BlurTestLayer()
        let filter = BlurTestSaturationFilter()
        layer.filters = [filter]

        let supported = RPlainBlurView.neutraliseSaturation(layer)
        let stillSupported = RPlainBlurView.neutraliseSaturation(layer)

        #expect(supported && stillSupported, "validated input permits clearing the material's plates")
        #expect(filter.inputAmount == 1)
        #expect(filter.writes == 1)
        #expect(layer.unvalidatedAccesses == 0)
        #expect(filter.unvalidatedAccesses == 0)
    }

    @Test("verified saturation clears a detached colour plate through the production guard")
    func supportedSaturationClearsPlate() {
        let layer = BlurTestLayer()
        let filter = BlurTestSaturationFilter()
        layer.filters = [filter]
        let plate = UIView()
        plate.backgroundColor = .systemPink
        #expect(plate.backgroundColor != .clear)

        var plateReads = 0
        RPlainBlurView.neutralise(plates: {
            plateReads += 1
            return [plate]
        }, backdrop: layer)

        #expect(plateReads == 1, "plates are read only after verified neutral saturation")
        #expect(plate.backgroundColor == .clear, "verified neutral saturation permits clearing")
        #expect(plate.superview == nil, "the sentinel stays away from UIKit's compositor")
        #expect(filter.inputAmount == 1)
        #expect(filter.writes == 1)
    }

    enum RaisingSaturation: CaseIterable, Sendable {
        case inputRead, inputWrite, layerWrite, layerReadBack

        fileprivate func layer() -> BlurTestLayer {
            let layer: BlurTestLayer
            switch self {
            case .inputRead:
                layer = BlurTestLayer()
                layer.filters = [BlurTestUnreadableFilter()]
            case .inputWrite:
                layer = BlurTestLayer()
                layer.filters = [BlurTestReadOnlyFilter()]
            case .layerWrite, .layerReadBack:
                let rejecting = BlurTestRejectingLayer()
                rejecting.rejectsRead = self == .layerReadBack
                layer = rejecting
                layer.filters = [BlurTestSaturationFilter()]
            }
            return layer
        }
    }

    @Test("advertised inputs and layer paths can genuinely raise undefined-key exceptions", arguments: RaisingSaturation.allCases)
    func throwingSaturation(reason: RaisingSaturation) {
        let probe = reason.layer()
        let completed = RObjCTry.tryBlock {
            switch reason {
            case .inputRead:
                _ = (probe.filters?.first as? NSObject)?.value(forKey: "inputAmount")
            case .inputWrite:
                (probe.filters?.first as? NSObject)?.setValue(1, forKey: "inputAmount")
            case .layerWrite:
                probe.setValue(1, forKeyPath: "filters.colorSaturate.inputAmount")
            case .layerReadBack:
                _ = probe.value(forKeyPath: "filters.colorSaturate.inputAmount")
            }
        }
        #expect(!completed, "the fixture must raise through Foundation's undefined-key behavior")
        #expect(!RPlainBlurView.neutraliseSaturation(reason.layer()), "an exception must become the plain-material fallback")
    }

    @Test("a silent write failure cannot report neutral saturation")
    func saturationReadBack() {
        let layer = BlurTestLayer()
        let filter = BlurTestSaturationFilter()
        layer.filters = [filter]
        layer.ignoresWrites = true

        #expect(!RPlainBlurView.neutraliseSaturation(layer))
        #expect(filter.inputAmount == 1.8)
    }

    @Test("native material and its original plates survive every exception", arguments: RaisingSaturation.allCases)
    func materialSurvivesSaturationFailure(reason: RaisingSaturation) {
        assertMaterialSurvives(reason.layer())
    }

    @Test("native material and its original plates survive a read-back mismatch")
    func materialSurvivesSaturationMismatch() {
        let layer = BlurTestLayer()
        layer.filters = [BlurTestSaturationFilter()]
        layer.ignoresWrites = true
        assertMaterialSurvives(layer)
    }

    private func assertMaterialSurvives(_ layer: CALayer) {
        let plate = UIView()
        let colour = UIColor.systemPink
        plate.backgroundColor = colour
        #expect(plate.backgroundColor != .clear)

        var plateReads = 0
        RPlainBlurView.neutralise(plates: {
            plateReads += 1
            return [plate]
        }, backdrop: layer)

        #expect(plateReads == 0, "failure returns before reading the material's plates")
        #expect(plate.backgroundColor == colour, "failure must preserve a non-clear plate through the production guard")
        #expect(plate.superview == nil, "the sentinel stays away from UIKit's compositor")

        for style in [UIBlurEffect.Style.systemUltraThinMaterialLight, .dark] {
            let effect = UIBlurEffect(style: style)
            let view = UIVisualEffectView(effect: effect)
            let window = UIWindow(frame: CGRect(origin: .zero, size: Self.band))
            view.frame = window.bounds
            window.addSubview(view)
            window.isHidden = false
            view.layoutIfNeeded()
            let originalEffect = view.effect
            // UIKit may expose no plates or only clear ones; preserve whatever native state it provides.
            let plates = Array(view.subviews.dropFirst())
            let colours = plates.map(\.backgroundColor)

            RPlainBlurView.neutralise(view, backdrop: layer)

            #expect(view.effect === originalEffect, "failure keeps the original native material")
            #expect(Array(view.subviews.dropFirst()) == plates, "failure keeps the original plate views")
            #expect(plates.map(\.backgroundColor) == colours, "failure must not clear the colour plates")
            view.removeFromSuperview()
            window.isHidden = true
        }
    }

    @Test("every page and sheet edge has the same ramp and strength on its own surface (F244)")
    func everyEdge() throws {
        let bottom = RProgressiveBlurStyle.pageBottom()
        #expect(bottom == .tabBarBlend, "a pushed page's foot is the shell's edge")
        let underlay = try #require(RProgressiveBlurStyle.pageBottom(tint: RColor.backgroundUnderlay).tint)
        #expect(underlay.start == RColor.backgroundUnderlay && underlay.end == RColor.backgroundUnderlay)
        #expect(RProgressiveBlurStyle.pageBottom(tint: RColor.backgroundUnderlay).anchorsToScreen)
        for (style, peak) in [(RProgressiveBlurStyle.insetTop(), RNumber.blurEdgePeak), (.insetBottom(), RNumber.blurEdgePeakBottom)] {
            let tint = try #require(style.tint)
            #expect(style.band == RDimension.blurEdgeRamp)
            #expect(style.maxRadius == RDimension.blurTabMax)
            #expect(style.saturation == 1)
            #expect(!style.anchorsToScreen, "a sheet doesn't reach the screen's edges")
            #expect(tint.start == RColor.backgroundRaised && tint.end == RColor.backgroundRaised)
            #expect(tint.endOpacity == peak && tint.endOpacity < 1)
            #expect(tint.curve == .fadeToCanvas)
        }
        #expect(RProgressiveBlurStyle.insetTop().edge == .top)
        #expect(RProgressiveBlurStyle.insetBottom().edge == .bottom)
    }

    @Test("the app asks for 120 Hz on iPhone")
    func highRefresh() {
        #expect(Bundle.main.object(forInfoDictionaryKey: "CADisableMinimumFrameDurationOnPhone") as? Bool == true)
    }
}

/// Keep test filters away from the compositor and record key paths that reach an unsupported input.
private class BlurTestLayer: CALayer {
    private var testFilters: [Any]?
    fileprivate let unresolvedPath = BlurTestUnresolvedPath()
    var unvalidatedAccesses = 0
    var ignoresWrites = false

    override var filters: [Any]? {
        get { testFilters }
        set { testFilters = newValue }
    }

    override func value(forKeyPath keyPath: String) -> Any? {
        guard keyPath.hasPrefix("filters.") else { return super.value(forKeyPath: keyPath) }
        guard keyPath == "filters.colorSaturate.inputAmount",
              let filter = testFilters?.first as? BlurTestNamedFilter else {
            unvalidatedAccesses += 1
            return unresolvedPath.value(forKeyPath: keyPath)
        }
        return filter.value(forKey: "inputAmount")
    }

    override func setValue(_ value: Any?, forKeyPath keyPath: String) {
        guard keyPath.hasPrefix("filters.") else {
            super.setValue(value, forKeyPath: keyPath)
            return
        }
        guard keyPath == "filters.colorSaturate.inputAmount",
              let filter = testFilters?.first as? BlurTestNamedFilter else {
            unvalidatedAccesses += 1
            unresolvedPath.setValue(value, forKeyPath: keyPath)
            return
        }
        guard !ignoresWrites else { return }
        filter.setValue(value, forKey: "inputAmount")
    }
}

private final class BlurTestRejectingLayer: BlurTestLayer {
    var rejectsRead = false

    override func value(forKeyPath keyPath: String) -> Any? {
        if rejectsRead {
            return unresolvedPath.value(forKeyPath: keyPath)
        }
        return super.value(forKeyPath: keyPath)
    }

    override func setValue(_ value: Any?, forKeyPath keyPath: String) {
        if !rejectsRead {
            unresolvedPath.setValue(value, forKeyPath: keyPath)
            return
        }
        super.setValue(value, forKeyPath: keyPath)
    }
}

/// CALayer accepts arbitrary undefined keys; a changed path's resolver need not do so.
private final class BlurTestUnresolvedPath: NSObject {
    override func value(forUndefinedKey key: String) -> Any? {
        super.value(forUndefinedKey: key)
    }
}

private class BlurTestNamedFilter: NSObject {
    @objc let name = "colorSaturate"
    private(set) var unvalidatedAccesses = 0

    override func value(forUndefinedKey key: String) -> Any? {
        unvalidatedAccesses += 1
        return super.value(forUndefinedKey: key)
    }
}

private class BlurTestUnreadableFilter: BlurTestFilter {
    override var inputKeys: [String] {
        ["inputAmount"]
    }
}

private final class BlurTestReadOnlyFilter: BlurTestUnreadableFilter {
    @objc var inputAmount: NSNumber {
        1.8
    }
}

private class BlurTestFilter: BlurTestNamedFilter {
    @objc var inputKeys: [String] {
        []
    }
}

private final class BlurTestUnexpectedFilter: BlurTestFilter {
    override var inputKeys: [String] {
        ["inputAmount"]
    }

    @objc let inputAmount = "unexpected"
}

private final class BlurTestSaturationFilter: BlurTestFilter {
    override var inputKeys: [String] {
        ["inputAmount"]
    }

    private(set) var writes = 0
    @objc dynamic var inputAmount: NSNumber = 1.8 {
        didSet { writes += 1 }
    }
}
