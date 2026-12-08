//
//  RTransport.swift
//  C24: the player's transport (Paper JR-2 row `1FMT-0`: tray `1FMV-0`, skips `1FN1-0` / `1FMW-0`,
//  raised play well `1FMY-0` with `1FMZ-0`, speed `1FMU-0`). A recessed 64 tray holds skip back 15,
//  the play/pause well and skip forward 30 (15 under a minute); the speed figure sits to its right.
//  The "..." Paper draws to the left opens a menu when the page gives one (`more`, the player
//  sheet, PS.sheet); without one its 44 slot stays empty so the tray stays centred as drawn.
//
//  The glyph follows the player's state, never the button: pause shows only while the player says
//  `.playing`. Buffering turns a ring around the glyph; the end offers "play again" with forward
//  disabled; a failure offers retry under "couldn't load this brief" (an episode's says "episode", P.load-audio);
//  offline disables the skips.
//  The well never glows (founder's rule for the transport).
//
import SwiftUI

struct RTransport: View {

    // MARK: Rules (pure)

    /// The well's glyph.
    enum Well: Equatable {
        case play, pause, retry
    }

    /// The one line above the tray, when the audio can't play.
    enum Line: Equatable {
        /// The audio couldn't be loaded; the line names what it was (a brief, or an episode).
        case failed(Flows.PlaybackItem.Kind)
        case offline

        var text: String {
            switch self {
            case .failed(.brief): "couldn't load this brief"
            case .failed(.episode): "couldn't load this episode"
            case .offline: "offline · it'll play when you're back online"
            }
        }

        var isFailure: Bool {
            if case .failed = self {
                true
            } else {
                false
            }
        }

        var spoken: String {
            text.replacingOccurrences(of: " · ", with: ", ")
        }
    }

    /// Everything the transport draws, from the player's state alone.
    struct Look: Equatable {
        var well: Well
        var wellLabel: String
        var buffering = false
        var backEnabled = true
        var forwardEnabled = true
        var line: Line?
    }

    enum Action: Equatable {
        case well, back, forward, speed
    }

    /// Skip back, and the scrubber's VoiceOver step.
    static let backSeconds: Double = 15
    /// Skip forward, for audio a minute or longer.
    static let forwardSeconds: Double = 30
    /// The speeds the "1.0×" control steps through, in order, then round again.
    static let speeds: [Double] = [1, 1.2, 1.5, 2, 0.8]
    /// How far a skip glyph turns while pressed, in degrees (C24).
    static let skipTurn: Double = 20

    /// Forward is 30, or 15 when the audio is under a minute.
    static func forwardStep(duration: Double?) -> Double {
        guard let duration, duration < ScrubberMath.oneCapsuleUnder else { return forwardSeconds }
        return backSeconds
    }

    /// `kind` is what the player holds (a brief when nothing is loaded): only the failure line reads it.
    static func look(for state: Flows.PlaybackState, kind: Flows.PlaybackItem.Kind = .brief) -> Look {
        switch state {
        case .idle:
            Look(well: .play, wellLabel: "play", backEnabled: false, forwardEnabled: false)
        case .paused:
            Look(well: .play, wellLabel: "play")
        case .playing:
            Look(well: .pause, wellLabel: "pause")
        case .buffering:
            Look(well: .play, wellLabel: "pause", buffering: true)
        case .ended:
            Look(well: .retry, wellLabel: "play again", forwardEnabled: false)
        case .failed:
            Look(well: .retry, wellLabel: "retry", backEnabled: false, forwardEnabled: false, line: .failed(kind))
        case .offline:
            Look(well: .play, wellLabel: "play", backEnabled: false, forwardEnabled: false, line: .offline)
        }
    }

    /// One tap, one command: rapid taps queue nothing beyond one command each.
    static func perform(_ action: Action, on playback: any Flows.Playback) {
        switch action {
        case .well:
            switch playback.state {
            case .playing, .buffering: playback.pause()
            default: playback.play()
            }
        case .back:
            playback.skip(by: -backSeconds)
        case .forward:
            playback.skip(by: forwardStep(duration: playback.duration ?? playback.item?.durationSeconds))
        case .speed:
            playback.rate = nextRate(after: playback.rate)
        }
    }

    static func nextRate(after rate: Double) -> Double {
        guard let index = speeds.firstIndex(where: { abs($0 - rate) < 0.01 }) else { return speeds[0] }
        return speeds[(index + 1) % speeds.count]
    }

    /// "1.0×", "1.2×".
    static func speedWords(_ rate: Double) -> String {
        let tenths = Int((rate * 10).rounded())
        return "\(tenths / 10).\(tenths % 10)\u{00D7}"
    }

    // MARK: View

    let playback: any Flows.Playback
    /// The "…" menu's rows (Paper 26OB-0; build note: chapters ›, download). Nil leaves the slot
    /// empty, as before; the menu opens through the page's `rMenuHost()`.
    var more: [RMenuRow]?
    /// S5 B: the well pulses once when the transport appears paused (a sheet that opens without playing): the one
    /// beat that says "this is waiting for you". Off by default; never while playing, loading or ended.
    var pulsesWell = false

    // S5 B, the pulse (designed, batch4-7dec/S5 NOTES §4)
    /// From the tap to the pulse: the sheet's rise (about 0.42 s) and a 0.1 s rest after it lands.
    static let pulseDelay: Double = 0.52
    /// How far the well swells, and how long the swell takes (ease-out) before `RMotion.pop` brings it home.
    static let pulseScale: Double = 1.06
    static let pulseRise: Double = 0.16
    /// The accent ring: it starts at this opacity on the well's edge, grows to this scale and fades out over this long.
    static let pulseRingOpacity: Double = 0.32
    static let pulseRingGrow: Double = 1.42
    static let pulseRingFade: Double = 0.7

    /// The pulse runs only for a transport asked to pulse that is resting paused.
    static func pulses(_ asked: Bool, state: Flows.PlaybackState) -> Bool {
        asked && state == .paused
    }

    @State private var wellSwollen = false
    /// The ring's way out, 0 (not drawn) to 1 (grown and gone).
    @State private var ringOut: Double = 0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var spin = false
    /// Taps on each skip: the ink ring turns once per tap (PLAN.md §2.3).
    @State private var backTaps = 0
    @State private var forwardTaps = 0

    private var look: Look {
        Self.look(for: playback.state, kind: playback.item?.kind ?? .brief)
    }

    var body: some View {
        let look = look
        VStack(spacing: RDimension.space3) {
            if let line = look.line {
                Text(line.text)
                    .rText(.metaLine)
                    .foregroundStyle(RColor.textLabel)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityLabel(line.spoken)
                    .rBlurReplace()
            }
            HStack(spacing: RDimension.space0) {
                if let more {
                    MoreButton(rows: more)
                } else {
                    // Paper's "..." slot with no menu given: nothing to tap; the tray stays centred
                    Color.clear
                        .frame(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget)
                        .accessibilityHidden(true)
                }
                Spacer(minLength: RDimension.space0)
                tray(look)
                Spacer(minLength: RDimension.space0)
                speed
            }
        }
        .animation(RMotion.snappy, value: look.line)
        .sensoryFeedback(RHaptic.error, trigger: look.line?.isFailure == true) { _, failed in failed }
    }

    // MARK: Tray

    /// The skips' 44 frames overlap the drawn 28 glyphs, so the tray keeps Paper's 22 inset and 20 gaps.
    private static let skipOverhang = (RDimension.sizeTouchTarget - RDimension.sizePlayerSkipIcon) / 2

    private func tray(_ look: Look) -> some View {
        HStack(spacing: RDimension.space5 - Self.skipOverhang) {
            skip(.back, enabled: look.backEnabled)
            well(look)
            skip(.forward, enabled: look.forwardEnabled)
        }
        .padding(.horizontal, RDimension.sizePlayerTrayInset - Self.skipOverhang)
        .frame(height: RDimension.sizePlayerTray)
        .background { recess }
    }

    /// Recessed, not a lighter fill: the wash shade with a deep top inner shade and a hairline (1FMV-0).
    private var recess: some View {
        RShape.pill
            .fill(RColor.surfaceWashPressed)
            .overlay {
                RShape.pill
                    .stroke(RColor.depthShadowSunken, lineWidth: RDimension.sizeBorderRing)
                    .blur(radius: RDimension.sizeBorderDefault)
                    .offset(y: RDimension.sizeBorderDefault)
                    .clipShape(RShape.pill)
            }
            .overlay {
                RShape.pill.strokeBorder(
                    contrast == .increased ? RColor.borderControl : RColor.depthStrokeOuter,
                    lineWidth: contrast == .increased ? RDimension.sizeBorderDefault : RDimension.sizeBorderHairline
                )
            }
    }

    private func skip(_ action: Action, enabled: Bool) -> some View {
        let back = action == .back
        let tint = contrast == .increased ? RColor.textPrimary : RColor.textSecondary
        return Button {
            if back {
                backTaps += 1
            } else {
                forwardTaps += 1
            }
            Self.perform(action, on: playback)
        } label: {
            Group {
                if DesignV2.inkIcons {
                    // the ink ring turns 28 degrees the way time jumps and springs home, once per tap; the
                    // number says the real step (D9: 15 on short audio)
                    RIcon(skipGlyph(back: back), size: RDimension.sizePlayerSkipIcon, tint: tint, act: back ? backTaps : forwardTaps)
                } else {
                    Image(back ? "skip-back-15" : "skip-forward-30")
                        .renderingMode(.template)
                        .resizable()
                        .foregroundStyle(tint)
                        .frame(width: RDimension.sizePlayerSkipIcon, height: RDimension.sizePlayerSkipIcon)
                }
            }
            .frame(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget)
            .contentShape(Rectangle())
        }
        // the ink skip turns on the tap itself, so the press no longer turns it
        .rButtonStyle(SkipPressStyle(turn: DesignV2.inkIcons ? 0 : (back ? -Self.skipTurn : Self.skipTurn)))
        .disabled(!enabled)
        .compositingGroup()
        .opacity(enabled ? 1 : RNumber.opacityDisabled)
        .accessibilityLabel(back ? "skip back 15 seconds" : forwardLabel)
        .accessibilityIdentifier(back ? "transport.back" : "transport.forward")
    }

    private func skipGlyph(back: Bool) -> RGlyph {
        if back {
            return .skipBack15
        }
        let step = Self.forwardStep(duration: playback.duration ?? playback.item?.durationSeconds)
        return step < Self.forwardSeconds ? .skipForward15 : .skipForward30
    }

    private var forwardLabel: String {
        let step = Int(Self.forwardStep(duration: playback.duration ?? playback.item?.durationSeconds))
        return "skip forward \(step) seconds"
    }

    private func well(_ look: Look) -> some View {
        Button {
            Self.perform(.well, on: playback)
        } label: {
            ZStack {
                if DesignV2.inkIcons {
                    // one ink icon whose glyph changes: play melts into pause, play or pause gathers into retry
                    // (PLAN.md §2.3), replacing the scale-and-fade morph
                    RIcon(inkGlyph(look.well), size: RDimension.sizePlayerPlayIcon, tint: RColor.iconDefault)
                } else {
                    glyph(look.well)
                        .id(look.well)
                        .transition(glyphTransition)
                }
                if look.buffering {
                    ring
                }
            }
            .frame(width: RDimension.sizeControlLarge, height: RDimension.sizeControlLarge)
            .contentShape(Rectangle())
        }
        .rButtonStyle(WellPressStyle())
        // S5 B: the ring leaves from behind the well, and the well swells once
        .background {
            Circle()
                .stroke(RColor.accentDefault, lineWidth: RDimension.sizeBorderRing)
                .modifier(WellPulseRing(out: ringOut, grows: !reduceMotion))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .scaleEffect(wellSwollen ? Self.pulseScale : 1)
        .task { await pulseOnce() }
        .animation(reduceMotion ? RMotion.standard(RNumber.motionDurationFast) : RMotion.standard(RNumber.motionDurationPlayMorph), value: look.well)
        .accessibilityLabel(look.wellLabel)
        .accessibilityIdentifier("transport.well")
        #if DEBUG
        .accessibilityValue(playback.state == .playing ? "playing" : "not playing")
        #endif
    }

    /// S5 B: one pulse per appearance, after the sheet has landed, and only if it is still resting paused then (a
    /// play pressed in the meantime needs no hint). Reduce Motion keeps the ring's fade and drops both scales.
    private func pulseOnce() async {
        guard Self.pulses(pulsesWell, state: playback.state) else { return }
        try? await Task.sleep(for: .seconds(Self.pulseDelay))
        guard !Task.isCancelled, Self.pulses(pulsesWell, state: playback.state) else { return }
        withAnimation(RMotion.standard(Self.pulseRingFade)) { ringOut = 1 }
        guard !reduceMotion else { return }
        withAnimation(RMotion.standard(Self.pulseRise)) { wellSwollen = true }
        try? await Task.sleep(for: .seconds(Self.pulseRise))
        withAnimation(RMotion.pop) { wellSwollen = false }
    }

    private func inkGlyph(_ well: Well) -> RGlyph {
        switch well {
        case .play: .play
        case .pause: .pause
        case .retry: .retry
        }
    }

    private func glyph(_ well: Well) -> some View {
        let symbol = switch well {
        case .play: "play.fill"
        case .pause: "pause.fill"
        case .retry: "arrow.clockwise"
        }
        return Image(systemName: symbol)
            .resizable()
            .scaledToFit()
            .foregroundStyle(RColor.iconDefault)
            .padding(RDimension.space1)
            .frame(width: RDimension.sizePlayerPlayIcon, height: RDimension.sizePlayerPlayIcon)
            .accessibilityHidden(true)
    }

    /// The play morph: scale 0.8 and an opacity cross (the glyphs aren't one symbol); a plain
    /// cross-fade with Reduce Motion.
    private var glyphTransition: AnyTransition {
        reduceMotion ? .opacity : .scale(scale: RNumber.motionScalePopoverFrom).combined(with: .opacity)
    }

    /// Buffering: a 2pt ring turns around the glyph; with Reduce Motion it holds still.
    private var ring: some View {
        Circle()
            .trim(from: 0, to: 0.7)
            .stroke(RColor.textLabel, style: StrokeStyle(lineWidth: RDimension.sizeBorderRing, lineCap: .round))
            .frame(width: RDimension.sizeControlIcon, height: RDimension.sizeControlIcon)
            .rotationEffect(.degrees(spin ? 360 : 0))
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(RMotion.spin) { spin = true }
            }
            .onDisappear { spin = false }
            .accessibilityHidden(true)
    }

    // MARK: Speed

    private var speed: some View {
        Button {
            Self.perform(.speed, on: playback)
        } label: {
            Text(Self.speedWords(playback.rate))
                .rText(.playerSpeed)
                .foregroundStyle(RColor.textSecondary)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: RDimension.sizeTouchTarget, minHeight: RDimension.sizeTouchTarget)
                .contentShape(Rectangle())
        }
        .rPress(small: true)
        // AX3: the controls keep their size
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .accessibilityLabel("speed")
        .accessibilityValue(Self.speedWords(playback.rate).replacingOccurrences(of: "\u{00D7}", with: " times"))
        .accessibilityIdentifier("transport.speed")
    }
}

extension RTextStyle {
    /// The speed figure beside the transport (Paper 1FMU-0: mono 15 on an 18 line).
    static let playerSpeed = RTextStyle(
        family: .mono,
        size: RDimension.fontSizePlayerSpeed,
        weight: .regular,
        tracking: RNumber.fontTrackingNone,
        leading: 1.2,
        relativeTo: .subheadline
    )
}

/// The "…" (Paper 26OB-0): three 4 dots in `icon.muted`, 4 apart, in a 44 frame; a tap opens the
/// menu, which grows out of it (RMenu).
private struct MoreButton: View {
    let rows: [RMenuRow]
    @State private var open = false
    @State private var taps = 0

    var body: some View {
        Button {
            taps += 1
            open = true
        } label: {
            Group {
                if DesignV2.inkIcons {
                    // the dots lean in, necks reach between them and let go as the menu pops (PLAN.md §2.3)
                    RIcon(.more, size: RDimension.sizePlayerMoreDot * RInkMetrics.grid / RInkMetrics.moreDot, tint: RColor.iconMuted, act: taps)
                } else {
                    HStack(spacing: RDimension.space1) {
                        ForEach(0 ..< 3, id: \.self) { _ in
                            Circle()
                                .fill(RColor.iconMuted)
                                .frame(width: RDimension.sizePlayerMoreDot, height: RDimension.sizePlayerMoreDot)
                        }
                    }
                }
            }
            .frame(width: RDimension.sizeTouchTarget, height: RDimension.sizeTouchTarget)
            .contentShape(Rectangle())
        }
        .rPress(small: true)
        .rMenuSource(isPresented: $open, rows: rows)
        .accessibilityLabel("more")
        .accessibilityIdentifier("transport.more")
    }
}

/// A skip: the arrow turns toward its direction while pressed and springs back (no turn with
/// Reduce Motion); the skip haptic on touch down.
private struct SkipPressStyle: ButtonStyle {
    let turn: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .rotationEffect(.degrees(configuration.isPressed && !reduceMotion ? turn : 0))
            .opacity(configuration.isPressed && reduceMotion ? RNumber.opacityPressed : 1)
            .animation(RMotion.snappy, value: configuration.isPressed)
            .sensoryFeedback(trigger: configuration.isPressed) { _, pressed in
                pressed ? RHaptic.skip : nil
            }
    }
}

/// The raised play well (Paper 1FMY-0: inner-top 1, inner 1, outer 0.5, contact 0 1 1.5, cast
/// 0 10 24 −10). Pressed, it shrinks to 0.94 and the cast collapses to the contact. Never lit.
/// S5 B: the pulse's ring on its way out. Not drawn at rest (`out` 0); from the first frame it stands at the ring's
/// opacity on the well's edge, then grows and fades together.
private struct WellPulseRing: ViewModifier, Animatable {
    var out: Double
    let grows: Bool

    var animatableData: Double {
        get { out }
        set { out = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(grows ? 1 + (RTransport.pulseRingGrow - 1) * out : 1)
            .opacity(out > 0 ? RTransport.pulseRingOpacity * (1 - out) : 0)
    }
}

private struct WellPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = RShape.pill
        return configuration.label
            .background {
                shape.fill(RColor.backgroundRaised)
                    .overlay(shape.strokeBorder(RColor.depthStrokeInner, lineWidth: RDimension.sizeBorderDefault))
                    .overlay(alignment: .top) {
                        shape.strokeBorder(RColor.depthStrokeInnerTop, lineWidth: RDimension.sizeBorderDefault)
                            .mask(alignment: .top) { Rectangle().frame(height: RDimension.sizeBorderDefault) }
                    }
                    .overlay(shape.stroke(RColor.depthStrokeOuter, lineWidth: RDimension.sizeBorderHairline))
                    .shadow(color: RColor.depthShadowContact, radius: 0.75, y: 1)
                    .shadow(color: pressed ? .clear : RColor.depthShadowCast, radius: 7, y: 10)
            }
            .scaleEffect(pressed && !reduceMotion ? RNumber.motionScalePressSmall : 1)
            .opacity(pressed && reduceMotion ? RNumber.opacityPressed : 1)
            .animation(pressed ? RMotion.standard(RNumber.motionDurationPressIn) : RMotion.snappy, value: pressed)
            .sensoryFeedback(trigger: pressed) { _, isPressed in
                isPressed ? RHaptic.press : nil
            }
    }
}

// MARK: - Lab

#if DEBUG
/// Lab page "transport": every sample scenario (paused, playing, played, quiet, buffering, failed,
/// offline, long, under a minute), each live on its own sample player, with its scrubber above.
struct RTransportGallery: View {
    @State private var players = Flows.PlaybackScenario.allCases.map { SamplePlayback(scenario: $0, clock: ContinuousClock()) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: RDimension.space10) {
                ForEach(players, id: \.scenario) { player in
                    VStack(alignment: .leading, spacing: RDimension.space4) {
                        Text(player.scenario.rawValue).rText(.labelMedium).foregroundStyle(RColor.textSecondary)
                        RScrubber(playback: player)
                        RTransport(playback: player)
                    }
                }
            }
            .padding(RDimension.spaceScreenMargin)
        }
        .accessibilityIdentifier("lab.transport")
    }
}

#Preview("transport") { RTransportGallery() }
#endif
