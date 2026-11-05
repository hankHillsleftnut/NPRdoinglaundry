//
//  RMotionModifiers.swift
//  The shared motion vocabulary (design-system/principles/motion-system.md §6–§8).
//  Every value comes from RMotion / RNumber / RDimension / RHaptic. Each modifier
//  reads Reduce Motion itself and falls back to a 140ms cross-fade, so screens
//  never branch on it.
//
import SwiftUI
import UIKit

// MARK: - Press

/// The three ways a tappable thing answers a touch (interaction-patterns.md, Press): cards and buttons
/// scale, words dim, rows wash.
enum RPressKind: Equatable {
    /// 0.98 for a large thing, 0.94 for a small one: in over 80ms, back on `snappy`. Reduce Motion: dims.
    case scale(small: Bool = false)
    /// Words, tabs and links dim to `opacity.pressed`: in over 80ms, back over 240ms.
    case dim
    /// A row's fill: `color` (default `surface.subtle`) on a `radius` corner (square when nil), in over
    /// 80ms and back over 240ms.
    case wash(Color = RColor.surfaceSubtle, radius: CGFloat? = nil)
}

/// The press look for one kind, for a button style that has extras of its own (a hit shape, a font).
/// Everything else uses `rPress(kind:)`.
struct RPressEffect: ViewModifier {
    let kind: RPressKind
    let pressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Dim and wash come in at once and go back slowly; under Reduce Motion both are the 140ms fade.
    private var fade: Animation {
        reduceMotion
            ? RMotion.standard(RNumber.motionDurationFast)
            : RMotion.standard(pressed ? RNumber.motionDurationPressIn : RNumber.motionDurationPressOut)
    }

    func body(content: Content) -> some View {
        switch kind {
        case let .scale(small):
            content
                .scaleEffect(pressed && !reduceMotion ? (small ? RNumber.motionScalePressSmall : RNumber.motionScalePress) : 1)
                .opacity(pressed && reduceMotion ? RNumber.opacityPressed : 1)
                .animation(pressed ? RMotion.standard(RNumber.motionDurationPressIn) : RMotion.snappy, value: pressed)
        case .dim:
            content
                .opacity(pressed ? RNumber.opacityPressed : 1)
                .animation(fade, value: pressed)
        case let .wash(color, radius):
            content
                .background(pressed ? color : .clear, in: RShape.rect(radius ?? RDimension.space0))
                .animation(fade, value: pressed)
        }
    }
}

/// Touch down answers in 80ms on the standard curve; release comes back (scale on snappy, dim and wash
/// over 240ms). Pass a haptic for lit or destructive actions (it fires once, on touch down).
struct RPressStyle: ButtonStyle {
    var kind: RPressKind = .scale()
    var haptic: SensoryFeedback?

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(RPressEffect(kind: kind, pressed: configuration.isPressed))
            .sensoryFeedback(trigger: configuration.isPressed) { _, pressed in
                pressed ? haptic : nil
            }
    }
}

extension View {
    /// Applies the press response to a Button's label. `small: true` is the 0.94 scale for small controls.
    func rPress(small: Bool = false, haptic: SensoryFeedback? = nil) -> some View {
        buttonStyle(RPressStyle(kind: .scale(small: small), haptic: haptic))
    }

    /// The press response of one kind: `.scale` for cards and buttons, `.dim` for words, tabs and links,
    /// `.wash` for rows.
    func rPress(kind: RPressKind, haptic: SensoryFeedback? = nil) -> some View {
        buttonStyle(RPressStyle(kind: kind, haptic: haptic))
    }
}

// MARK: - Appear (stagger)

private struct RAppear: ViewModifier {
    let index: Int
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        // Items past staggerMax arrive together with the last staggered one.
        let step = min(index, Int(RNumber.motionStaggerMax) - 1)
        content
            .opacity(shown ? 1 : 0)
            .offset(y: shown || reduceMotion ? 0 : RDimension.motionAppearRise)
            .blur(radius: shown || reduceMotion ? 0 : RDimension.motionAppearBlurFrom)
            .onAppear {
                let animation = reduceMotion
                    ? RMotion.standard(RNumber.motionDurationFast)
                    : RMotion.standard(RNumber.motionDurationSlow).delay(Double(step) * RNumber.motionStagger)
                withAnimation(animation) { shown = true }
            }
    }
}

extension View {
    /// Rises 8pt and sharpens from 8pt of blur, top to bottom, 60ms apart.
    func rAppear(index: Int = 0) -> some View { modifier(RAppear(index: index)) }
}

// MARK: - Pop

private struct RPop<T: Equatable>: ViewModifier {
    let trigger: T
    let haptic: SensoryFeedback?
    @State private var scale: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .onChange(of: trigger) { _, _ in
                guard !reduceMotion else { return }
                scale = RNumber.motionScalePopoverFrom
                withAnimation(RMotion.pop) { scale = 1 }
            }
            .sensoryFeedback(trigger: trigger) { _, _ in haptic }
    }
}

extension View {
    /// A delight pop (~10% overshoot). Use rarely: knows-you-well, a goal met, the first episode ready.
    func rPop(trigger: some Equatable, haptic: SensoryFeedback? = RHaptic.confirm) -> some View {
        modifier(RPop(trigger: trigger, haptic: haptic))
    }
}

// MARK: - Shake

private struct ShakeEffect: GeometryEffect {
    var travel: CGFloat
    var animatableData: CGFloat
    func effectValue(size _: CGSize) -> ProjectionTransform {
        // Three oscillations that die out as the animation completes.
        let x = travel * sin(animatableData * .pi * 6) * (1 - animatableData)
        return ProjectionTransform(CGAffineTransform(translationX: x, y: 0))
    }
}

private struct RShake<T: Equatable>: ViewModifier {
    let trigger: T
    @State private var progress: CGFloat = 1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .modifier(ShakeEffect(travel: reduceMotion ? 0 : RDimension.motionShakeDistance, animatableData: progress))
            .onChange(of: trigger) { _, _ in
                progress = 0
                withAnimation(RMotion.standard(RNumber.motionDurationSlow * 2)) { progress = 1 }
            }
            .sensoryFeedback(RHaptic.warning, trigger: trigger)
    }
}

extension View {
    /// Error shake: 6pt, three oscillations, with the warning haptic.
    func rShake(trigger: some Equatable) -> some View { modifier(RShake(trigger: trigger)) }
}

// MARK: - Blur replace (changing text)

private struct RBlurReplace: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(reduceMotion ? .opacity : .interpolate)
            .transition(.rBlurReplace(reduceMotion: reduceMotion))
    }
}

extension AnyTransition {
    /// In on curve.standard 280 with the blur; out faster, on curve.exit 200 (craft 1.8).
    /// Reduce Motion: a 140ms cross-fade, no blur (motion-system §8). For views that choose
    /// their transition at runtime; otherwise use `.rBlurReplace()`.
    static func rBlurReplace(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return AnyTransition.opacity.animation(RMotion.standard(RNumber.motionDurationFast))
        }
        return .asymmetric(
            insertion: AnyTransition(.blurReplace).animation(RMotion.standard(RNumber.motionDurationSlow)),
            removal: AnyTransition(.blurReplace).animation(RMotion.exit(RNumber.motionDurationBase))
        )
    }
}

extension View {
    /// Text or a line that comes and goes blurs out and in rather than double-printing. The
    /// timing travels with the transition, so callers only insert or remove the view.
    func rBlurReplace() -> some View {
        modifier(RBlurReplace())
    }
}

// MARK: - Quick swap (one line replacing another)

extension AnyTransition {
    /// Quick Swap (interaction-patterns 14): the old text blurs out in `instant` 80 on `exit`, and only
    /// then the new text blurs in on `fast` 140 on `standard`, so the two never overlap. About 220 in all
    /// against Settle In Place's 480. Reduce Motion: a 140ms cross-fade, no blur.
    static func rQuickSwap(reduceMotion: Bool) -> AnyTransition {
        if reduceMotion {
            return AnyTransition.opacity.animation(RMotion.standard(RNumber.motionDurationFast))
        }
        return .asymmetric(
            insertion: AnyTransition(.blurReplace)
                .animation(RMotion.standard(RNumber.motionDurationFast).delay(RNumber.motionDurationInstant)),
            removal: AnyTransition(.blurReplace).animation(RMotion.exit(RNumber.motionDurationInstant))
        )
    }
}

private struct RQuickSwap: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transition(.rQuickSwap(reduceMotion: reduceMotion))
    }
}

extension View {
    /// A line that is replaced by another in the same place (the next question): out fast, then in, no
    /// overlap. The parent keeps both in one `ZStack` so the swap never moves the layout, and gives the
    /// change `.animation(_:value:)` so it is animated. Pattern: Quick Swap.
    func rQuickSwap() -> some View {
        modifier(RQuickSwap())
    }
}

// MARK: - Life (ambient float)

private struct RLastTouchKey: EnvironmentKey { static let defaultValue: Date = .distantPast }
extension EnvironmentValues {
    /// When the person last touched the screen. Set once at the root with `.rLifeHost()`.
    var rLastTouch: Date {
        get { self[RLastTouchKey.self] }
        set { self[RLastTouchKey.self] = newValue }
    }
}

/// Notes every touch on the window without taking part in gesture recognition, so
/// buttons, pickers and scroll views keep working (a full-screen DragGesture did not).
private final class TouchObserver: UIGestureRecognizer {
    var onTouch: (() -> Void)?

    override func touchesBegan(_: Set<UITouch>, with _: UIEvent) {
        onTouch?()
        state = .failed
    }
}

/// Installs the observer when its host view joins a window and removes it when it leaves,
/// so it never misses the window (an async lookup could run before the view had one).
private final class TouchObserverHostView: UIView {
    let observer = TouchObserver()

    override func willMove(toWindow newWindow: UIWindow?) {
        super.willMove(toWindow: newWindow)
        observer.view?.removeGestureRecognizer(observer)
        newWindow?.addGestureRecognizer(observer)
    }
}

private struct TouchObserverInstaller: UIViewRepresentable {
    let onTouch: () -> Void

    func makeUIView(context _: Context) -> TouchObserverHostView {
        let view = TouchObserverHostView()
        view.isUserInteractionEnabled = false
        view.observer.cancelsTouchesInView = false
        view.observer.delaysTouchesBegan = false
        view.observer.delaysTouchesEnded = false
        view.observer.onTouch = onTouch
        return view
    }

    func updateUIView(_ view: TouchObserverHostView, context _: Context) {
        view.observer.onTouch = onTouch
    }
}

private struct RLifeHost: ViewModifier {
    @State private var lastTouch: Date = .distantPast
    func body(content: Content) -> some View {
        content
            .environment(\.rLastTouch, lastTouch)
            .background(TouchObserverInstaller {
                let now = Date()
                if now.timeIntervalSince(lastTouch) > 1 {
                    lastTouch = now
                }
            })
    }
}

private struct RFloat: ViewModifier {
    let phase: Double
    @State private var start = Date()
    /// Eases to 0 while the person is touching, back to 1 after motion.life.resumeAfter.
    @State private var strength: CGFloat = 1
    @Environment(\.rLastTouch) private var lastTouch
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    func body(content: Content) -> some View {
        if reduceMotion || ProcessInfo.processInfo.isLowPowerModeEnabled || scenePhase != .active {
            content
        } else {
            TimelineView(.animation) { context in
                let t = context.date.timeIntervalSince(start) / RNumber.motionLifeFloatPeriod
                content.offset(y: RDimension.motionLifeFloatAmplitude * strength * sin((t + phase) * 2 * .pi))
            }
            // task(id:) cancels the previous wait on each new touch, so only the last one resumes.
            .task(id: lastTouch) {
                guard lastTouch != .distantPast else { return }
                withAnimation(RMotion.standard(RNumber.motionDurationSlow)) { strength = 0 }
                do { try await Task.sleep(for: .seconds(RNumber.motionLifeResumeAfter)) } catch { return }
                withAnimation(RMotion.gentle) { strength = 1 }
            }
        }
    }
}

extension View {
    /// Ambient drift (§7): 2pt on a 5s sine. One per screen at most. Give neighbours different phases.
    /// Stills while the person touches the screen (needs `.rLifeHost()` at the root).
    func rFloat(phase: Double = 0) -> some View { modifier(RFloat(phase: phase)) }

    /// Put once at the app's root so ambient motion knows when the person is touching.
    func rLifeHost() -> some View { modifier(RLifeHost()) }
}

// MARK: - Scroll lag (tiles)

extension View {
    /// Tiles lag a little behind the scroll and settle (founder, 20 Oct): up to 6pt and 1.5°.
    func rScrollLag() -> some View {
        scrollTransition(.interactive, axis: .horizontal) { content, phase in
            content
                .offset(x: phase.value * RDimension.motionScrollLagMaxOffset)
                .rotationEffect(.degrees(phase.value * RNumber.motionScrollLagMaxTilt))
        }
    }
}
