//
//  PlanButton.swift
//  PW.paywall: "the plans are the buttons" (Paper ON-12 22MG-0). Two equal 52-tall pills, 12 apart:
//  c:button/secondary/plan-monthly 22MM-0 (background.raised, depth.boxShadow.paywall.planMonthly)
//  and c:button/lit/plan-yearly 22MH-0 (the glow.primary gradient, depth.boxShadow.paywall.planYearly,
//  halo kept on this screen: founder 26 Oct night, PW-Q4 A) with c:badge/save 22MI-0 straddling its top
//  edge. Label: the price (font-text text-md medium) then the period (text-md regular; text.secondary
//  on the monthly, the lit foreground at opacity.pending on the yearly), spacing-1 apart. A tap buys
//  the plan (PW.purchase): the model hands the choice to the store. The price is always the store's own,
//  for one period, and it is the largest pricing on the page (App Review 3.1.2). The yearly one can nudge
//  (see `rNudge`).
//
import SwiftUI

struct PlanButton: View {
    let plan: Flows.Plan
    /// The lit yearly plan (one lit object per screen) or the raised monthly one.
    let lit: Bool
    /// "save 20%", drawn on the lit plan only.
    var saving: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: RDimension.space1) {
                Text(plan.displayPrice)
                    .rText(.textMdMedium)
                    .foregroundStyle(lit ? RColor.glowPrimaryForeground : RColor.textPrimary)
                Text("/ \(plan.period.rawValue)")
                    .rText(.textMd)
                    .foregroundStyle(lit ? RColor.glowPrimaryForeground : RColor.textSecondary)
                    .opacity(lit ? RNumber.opacityPending : 1)
            }
            .frame(maxWidth: .infinity, minHeight: RDimension.sizePlanButton)
            .background { surface }
            .overlay(alignment: .top) {
                // the badge's middle sits on the button's top edge (Paper top −11 on a 22 badge)
                if let saving, lit {
                    SaveBadge(text: saving)
                        .offset(y: -RDimension.sizeSaveBadgeHeight / 2)
                }
            }
            .contentShape(RShape.pill)
        }
        .rPress(haptic: RHaptic.press)
        .accessibilityLabel(Self.spoken(plan: plan, saving: lit ? saving : nil))
        .accessibilityIdentifier("paywall.plan.\(plan.period.rawValue)")
    }

    @ViewBuilder private var surface: some View {
        if lit {
            RShape.pill
                .fill(LinearGradient(
                    colors: [RColor.glowPrimaryGradientTop, RColor.glowPrimaryGradientBottom],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .rBoxShadows(RElevation.boxShadowPaywallPlanYearly, radius: RDimension.radiusControl)
        } else {
            RShape.pill
                .fill(RColor.backgroundRaised)
                .rBoxShadows(RElevation.boxShadowPaywallPlanMonthly, radius: RDimension.radiusControl)
        }
    }

    /// "$239.99 per year, save 20%"; with a trial this person can have, ", after one month free".
    static func spoken(plan: Flows.Plan, saving: String?) -> String {
        let price = "\(plan.displayPrice) per \(plan.period.rawValue)"
        let saved = saving.map { "\(price), \($0)" } ?? price
        return plan.offeredTrial.map { "\(saved), after \(PaywallWords.trialWords($0)) free" } ?? saved
    }
}

/// c:badge/save 22MI-0: 76×22, background.raised pill, a primary-ring hairline and contact; label
/// font-label text-sm medium accent.text. It is part of the lit plan (VoiceOver reads it there).
private struct SaveBadge: View {
    let text: String

    var body: some View {
        Text(text)
            .rText(.pillAction)
            .foregroundStyle(RColor.accentText)
            .frame(minWidth: RDimension.sizeSaveBadgeWidth, minHeight: RDimension.sizeSaveBadgeHeight)
            .background(RColor.backgroundRaised, in: RShape.pill)
            .rBoxShadows(RElevation.boxShadowPaywallSaveBadge, radius: RDimension.radiusControl)
            // the badge is a tag on the button, read with it: it grows with text only so far, so at
            // accessibility sizes it never covers the price
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .accessibilityHidden(true)
    }
}

// MARK: - The nudge (founder, 26 Oct night; scopes/PW.paywall.md §6a)

/// The nudge's rules, apart from the view so they can be tested: whether it moves (not under Reduce
/// Motion: the haptic alone), and the haptic gate (motion-system §5: at most one haptic per 80 ms,
/// motion.duration.instant), so quick taps never stack two haptics.
struct NudgeRules {
    /// The nudge scales only when Reduce Motion is off.
    static func moves(reduceMotion: Bool) -> Bool {
        !reduceMotion
    }

    /// When the last haptic fired.
    private(set) var lastHaptic: ContinuousClock.Instant?

    /// True when a haptic may fire at `now`; records it when it does.
    mutating func allowHaptic(at now: ContinuousClock.Instant) -> Bool {
        if let lastHaptic, lastHaptic.duration(to: now) < .seconds(RNumber.motionDurationInstant) {
            return false
        }
        lastHaptic = now
        return true
    }
}

/// A barely visible nudge: 1.0 → motion.scale.nudge (rising on the standard curve over
/// motion.duration.fast) → 1.0 (settling on the snappy spring), with one selection haptic on the frame
/// the scale peaks. Each change of `trigger` nudges once; a tap during a nudge restarts it from where it
/// is, and only the latest nudge's peak may fire the haptic (an interrupted one never does). Reduce
/// Motion: the haptic alone, nothing moves. Haptics pass the 80 ms gate.
private struct RNudge<Trigger: Equatable>: ViewModifier {
    let trigger: Trigger
    @State private var scale: CGFloat = 1
    @State private var peaks = 0
    @State private var latest = 0
    @State private var rules = NudgeRules()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .scaleEffect(scale)
            .onChange(of: trigger) { _, _ in
                latest += 1
                let nudge = latest
                guard NudgeRules.moves(reduceMotion: reduceMotion) else {
                    peak()
                    return
                }
                withAnimation(RMotion.standard(RNumber.motionDurationFast)) {
                    scale = RNumber.motionScaleNudge
                } completion: {
                    // an interrupted nudge's completion stays silent: only the latest peaks
                    guard nudge == latest else { return }
                    peak()
                    withAnimation(RMotion.snappy) { scale = 1 }
                }
            }
            .sensoryFeedback(RHaptic.select, trigger: peaks)
    }

    private func peak() {
        if rules.allowHaptic(at: .now) {
            peaks += 1
        }
    }
}

extension View {
    /// The paywall's nudge of the lit plan (see `RNudge`).
    func rNudge(trigger: some Equatable) -> some View {
        modifier(RNudge(trigger: trigger))
    }
}
