//
//  PrivacyPage.swift
//  PV.privacy, ON-5 (Paper p-J-0 16FA-0, approved "from 05"): the privacy moment, before the first question
//  (App Review 5.1.2(i), 29 Dec; it sat in the middle of the questions, change 44). The progress line empty; no
//  back chevron in the first run (it is the run's first page) and nothing on the right (no skip); a lock in a
//  raised lit disc inside soft sky rings (screen-rules 3); the inky title, one plain description, the outside
//  companies by name with what each is sent (audit H5), and the policy link (screen-rules 2). The page moves on
//  only with "i agree" (founder, 5 Nov, F53: one button and nothing else moves it; App Review 5.1.2(i), 29 Dec:
//  that button is the agreement, and "not now" under it stays on the page and says why Retro can't go on); the
//  policy link opens the paywall's privacy destination; VoiceOver has an "i agree" action on the words. On a
//  short phone or at accessibility sizes the orb drops its outer ring and the column scrolls.
//  App Review 5.1.1(v) (29 Dec): under the "not now" line sit settings' own two ways out, "sign out" and
//  "delete account…" (`PrivacyWayOut`), so nobody who will not agree is held on the page; "i agree" stays the one
//  lit button. Retro stops reading when either opens.
//  Data and decisions come only through `PrivacyModel`.
//
import SwiftUI

extension RTextStyle {
    /// A purpose page's one description: the text face at --text-body, card tracking, leading
    /// snug (Paper 1F80-0).
    static let purposeDescription = RTextStyle(
        family: .text,
        size: RDimension.fontSizeBody,
        weight: .regular,
        tracking: RNumber.fontTrackingCard,
        leading: RTextStyle.body.leading,
        relativeTo: .body
    )
}

struct PrivacyPage: View {
    let model: PrivacyModel
    var progress: FlowProgress = PrivacyModel.progress
    /// Settings' sign out and delete account, offered once "not now" was pressed. Empty (samples with nobody signed
    /// in, or the live flows still being made) offers neither.
    var wayOut = PrivacyWayOut()

    @Environment(\.rCompactHeight) private var compactHeight
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where the progress line is drawn: `from` on the first frame, `to` once the page is up.
    @State private var shownProgress: Double?
    @State private var overflows = false
    /// The sign-out sheet is up (settings' own sheet, on the host's flow).
    @State private var signingOut = false

    /// 20 on the smallest phones (craft 8.4), 24 elsewhere.
    private var margin: CGFloat {
        compactHeight ? RDimension.space5 : RDimension.spaceScreenMargin
    }

    /// A short phone or accessibility text: the orb keeps its lit disc and inner ring only.
    private var compactOrb: Bool {
        compactHeight || dynamicTypeSize.isAccessibilitySize
    }

    var body: some View {
        VStack(spacing: RDimension.space0) {
            // the progress line, and the quiet back chevron where the host gives a way back; nothing on the right (screen-rules 6)
            RFlowTopRow(
                fraction: shownProgress ?? (reduceMotion ? progress.to : progress.from), id: "privacy", margin: margin,
                back: model.hasBack ? { model.back() } : nil
            )
            GeometryReader { proxy in
                ScrollView {
                    column
                        .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollBounceBehavior(.basedOnSize)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentSize.height > geometry.containerSize.height
                } action: { _, now in
                    overflows = now
                }
                // F244: soft edges top and bottom where the list meets the fixed controls
                .rInsetEdges(active: overflows, surface: RColor.backgroundCanvas)
            }
            bottom
        }
        .background(RColor.backgroundCanvas.ignoresSafeArea())
        .task { await model.run() }
        .onAppear {
            shownProgress = progress.to
            AccessibilityNotification.Announcement(PrivacyModel.arrival).post()
        }
        .onDisappear { model.pageLeft() }
        .onChange(of: model.hasDeclined) { _, declined in
            if declined {
                AccessibilityNotification.Announcement(PrivacyModel.notNowLine).post()
            }
        }
        .sheet(isPresented: policyShown) {
            if let url = model.policy {
                PolicyBrowser(url: url) { model.policyClosed() }
                    .ignoresSafeArea()
            }
        }
        .modifier(PrivacyWayOutPresenting(wayOut: wayOut, signingOut: $signingOut))
        .accessibilityIdentifier("screen.ON-5")
    }

    // MARK: - The column

    /// Orb, then the words, centred in the space between the bar and the composer (Paper 1F7X-0).
    private var column: some View {
        VStack(spacing: compactHeight ? RDimension.space6 : RDimension.space8) {
            // F325: the rings and marks round the lock turn like a safe's dial, once, by itself; the lock stays the lock
            PrivacyDialOrb(compact: compactOrb)
                .rAppear(index: 0)
            VStack(spacing: RDimension.space3) {
                Text(PrivacyModel.title)
                    .rText(.inkTitle)
                    .foregroundStyle(RColor.textPrimary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityAction(named: PrivacyModel.agreeTitle) { model.agree() }
                    .accessibilityIdentifier("privacy.title")
                    .rBalancedLines()
                    .rAppear(index: 1)
                // F325: the description never changes while the dial plays
                Text(PrivacyModel.body)
                    .rText(.purposeDescription)
                    .foregroundStyle(RColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAction(named: PrivacyModel.agreeTitle) { model.agree() }
                    .accessibilityIdentifier("privacy.body")
                    .rBalancedLines()
                    .rAppear(index: 2)
                // audit H5: the companies, by name, and what each one is sent
                providers
                    .rAppear(index: 3)
                if model.hasPolicy {
                    policyLink
                        .rAppear(index: 4)
                }
            }
            .frame(maxWidth: RDimension.layoutReadingWidth)
        }
        .padding(.horizontal, margin)
        // Paper 1F7X-0 pads below only, so the column sits a little above the middle
        .padding(.bottom, compactHeight ? RDimension.space6 : RDimension.space8)
    }

    private var providers: some View {
        VStack(spacing: RDimension.space1) {
            ForEach(PrivacyModel.providers) { provider in
                Text(provider.line)
                    .rText(.metaLine)
                    .foregroundStyle(RColor.textLabel)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .rBalancedLines()
                    // a clean spoken pause instead of the middle dot
                    .accessibilityLabel("\(provider.name): \(provider.sees)")
            }
        }
        .padding(.top, RDimension.space1)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: PrivacyModel.agreeTitle) { model.agree() }
        .accessibilityIdentifier("privacy.providers")
    }

    private var policyLink: some View {
        Button(PrivacyModel.policyLink) { model.openPolicy() }
            .rText(.textMd)
            .foregroundStyle(RColor.textLink)
            .multilineTextAlignment(.center)
            .frame(minHeight: RDimension.sizeTouchTarget)
            .padding(.horizontal, RDimension.space3)
            .contentShape(Rectangle())
            .rPress(small: true)
            .accessibilityRemoveTraits(.isButton)
            .accessibilityAddTraits(.isLink)
            .accessibilityHint("opens in a browser sheet")
            .accessibilityIdentifier("privacy.policy")
    }

    // MARK: - The composer

    /// "i agree": the one way on (F53), and the agreement (App Review 5.1.2(i)). Under it, a pair apart as an action
    /// and its cancel sit, the quiet "not now"; pressed, it gives its place to one line on why Retro can't go on, and
    /// "i agree" stays. Under that line, as quiet as "not now" was, the two ways out: "sign out" and "delete account…"
    /// (settings' own flows). The composer's speaking bar is gone from this page, since its taps and corner used to move on.
    private var bottom: some View {
        VStack(spacing: RSpace.pair) {
            RButton(title: PrivacyModel.agreeTitle) { model.agree() }
                .accessibilityIdentifier("privacy.agree")
            if model.hasDeclined {
                Text(PrivacyModel.notNowLine)
                    .rText(.textMd)
                    .foregroundStyle(RColor.textSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .rBalancedLines()
                    // the line takes the place "not now" held, so nothing above it moves
                    .frame(maxWidth: .infinity, minHeight: RDimension.sizeControlDefault)
                    .transition(.rBlurReplace(reduceMotion: reduceMotion))
                    .accessibilityIdentifier("privacy.notNowLine")
                if !wayOut.isEmpty {
                    PrivacyWayOutActions(wayOut: wayOut, signOut: { openSignOut() }, delete: { openDelete() })
                        .transition(.rBlurReplace(reduceMotion: reduceMotion))
                }
            } else {
                RButton(title: PrivacyModel.notNowTitle, variant: .text) { model.notNow() }
                    .transition(.rBlurReplace(reduceMotion: reduceMotion))
                    .accessibilityIdentifier("privacy.notNow")
            }
        }
        .animation(RMotion.gated(RMotion.standard(RNumber.motionDurationBase), reduceMotion: reduceMotion), value: model.hasDeclined)
        // the ways out are made by the host a moment after the page: one that arrives late fades in, never pops
        .animation(RMotion.gated(RMotion.standard(RNumber.motionDurationBase), reduceMotion: reduceMotion), value: wayOut.count)
        .padding(.horizontal, margin)
        .padding(.bottom, RDimension.space2)
    }

    /// "sign out": Retro stops reading, the unsent count is read again, and settings' sheet opens (as the settings page does).
    private func openSignOut() {
        model.wayOutOpened()
        wayOut.signOut?.refresh()
        signingOut = true
    }

    /// "delete account…": Retro stops reading and settings' dialog asks. Nothing is deleted before its own confirm.
    private func openDelete() {
        model.wayOutOpened()
        wayOut.deletion?.ask()
    }

    private var policyShown: Binding<Bool> {
        Binding(
            get: { model.isPolicyOpen },
            set: { shown in
                if !shown {
                    model.policyClosed()
                }
            }
        )
    }
}

// MARK: - The orb

/// The lock in a raised lit disc inside two soft sky rings (Paper 1F82-0 / 1F83-0 / 1F84-0):
/// a 176 radial wash with a wide sky glow, a 128 ring with a top highlight and a sky shadow under
/// it, and the 76 lit disc. Compact keeps the ring and the disc. Decorative: hidden from VoiceOver.
struct PrivacyOrb: View {
    var compact = false

    private static let outer: CGFloat = 176 // literal-ok: Paper 1F82-0
    private static let ring: CGFloat = 128 // literal-ok: Paper 1F83-0
    private static let disc: CGFloat = 76 // literal-ok: Paper 1F84-0

    var body: some View {
        ZStack {
            if !compact {
                outerWash
            }
            ring
            disc
        }
        .frame(width: compact ? Self.ring : Self.outer, height: compact ? Self.ring : Self.outer)
        .accessibilityHidden(true)
    }

    /// Paper's radial (farthest corner): orb.washCentre easing to orb.washEdge by 62%, then
    /// nothing, over the wide orb.glow (0 0 70 −10).
    private var outerWash: some View {
        Circle()
            .fill(RadialGradient(
                stops: [
                    .init(color: RColor.orbWashCentre, location: 0),
                    .init(color: RColor.orbWashEdge, location: 0.62), // literal-ok: Paper stop position
                    .init(color: .clear, location: 1),
                ],
                center: .center,
                startRadius: 0,
                endRadius: Self.outer / 2 * 2.squareRoot() // literal-ok: farthest corner of the box
            ))
            .frame(width: Self.outer, height: Self.outer)
            .background {
                OutsideGlow(
                    diameter: Self.outer,
                    color: RColor.orbGlow,
                    blur: 35, // literal-ok: Paper blur 70
                    spread: -10, // literal-ok: Paper spread
                    y: 0
                )
            }
    }

    /// The ring (Paper 1F83-0): inset 0 1 0 depth.stroke.innerTop, inset 0.5 orb.ringEdge, and
    /// orb.ringShadow cast below it (0 14 34 −10).
    private var ring: some View {
        InsetShadow(diameter: Self.ring, color: RColor.depthStrokeInnerTop, blur: 0, y: RDimension.sizeBorderDefault)
            .overlay {
                Circle().strokeBorder(RColor.orbRingEdge, lineWidth: RDimension.sizeBorderHairline)
            }
            .frame(width: Self.ring, height: Self.ring)
            .background {
                OutsideGlow(
                    diameter: Self.ring,
                    color: RColor.orbRingShadow,
                    blur: 17, // literal-ok: Paper blur 34
                    spread: -10, // literal-ok: Paper spread
                    y: 14 // literal-ok: Paper offset
                )
            }
    }

    /// The one lit object on the page (Paper 1F84-0), its box-shadows one for one: the primary
    /// gradient; inset rim 0 1.5 0, edge 0 −1 1.5, bloom 0 0 14; an outer 1 ring; halos 0 0 26 −2
    /// and 0 12 28 −8. Then Paper's own lock, keyhole and all (1F85-0, 30 on the 24 grid).
    private var disc: some View {
        Circle()
            .fill(LinearGradient(
                colors: [RColor.glowPrimaryGradientTop, RColor.glowPrimaryGradientBottom],
                startPoint: .top,
                endPoint: .bottom
            ))
            .overlay { InsetShadow(diameter: Self.disc, color: RColor.glowPrimaryBloomLit, blur: 7, y: 0) } // literal-ok: Paper blur 14
            .overlay { InsetShadow(diameter: Self.disc, color: RColor.glowPrimaryEdge, blur: 0.75, y: -1) } // literal-ok: Paper 0 −1 1.5
            .overlay { InsetShadow(diameter: Self.disc, color: RColor.glowPrimaryRim, blur: 0, y: 1.5) } // literal-ok: Paper 0 1.5 0
            .overlay {
                Circle()
                    .inset(by: -RDimension.sizeBorderDefault / 2)
                    .stroke(RColor.glowPrimaryRing, lineWidth: RDimension.sizeBorderDefault)
            }
            .frame(width: Self.disc, height: Self.disc)
            .background {
                ZStack {
                    OutsideGlow(diameter: Self.disc, color: RColor.glowPrimaryHalo, blur: 13, spread: -2, y: 0) // literal-ok: Paper 0 0 26 −2
                    OutsideGlow(diameter: Self.disc, color: RColor.glowPrimaryHalo, blur: 14, spread: -8, y: 12) // literal-ok: Paper 0 12 28 −8
                }
            }
            .overlay {
                Group {
                    if DesignV2.inkIcons {
                        // the hero: the shackle drops shut once as the page appears (PLAN.md §2.8)
                        RIcon(.lock, size: Self.lock, tint: RColor.glowPrimaryForeground, arrives: true)
                    } else {
                        Image("privacy-lock")
                            .renderingMode(.template)
                            .resizable()
                            .foregroundStyle(RColor.glowPrimaryForeground)
                            .frame(width: Self.lock, height: Self.lock)
                    }
                }
            }
    }

    private static let lock: CGFloat = 30 // literal-ok: Paper 1F85-0
}

/// A CSS inset box-shadow on a circle: everything outside a copy of the circle moved by `y`,
/// blurred, and seen only inside the circle (a crescent for an offset, a soft inner bloom for none).
private struct InsetShadow: View {
    let diameter: CGFloat
    let color: Color
    let blur: CGFloat
    let y: CGFloat

    var body: some View {
        // the shadow comes from outside the circle: room for the blur and the offset
        let canvas = diameter + 4 * blur + 2 * abs(y) + 2 // literal-ok: geometry
        Rectangle()
            .fill(color)
            .frame(width: canvas, height: canvas)
            .mask {
                Rectangle()
                    .overlay {
                        Circle()
                            .frame(width: diameter, height: diameter)
                            .offset(y: y)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
            .blur(radius: blur)
            .frame(width: diameter, height: diameter)
            .clipShape(Circle())
            .allowsHitTesting(false)
    }
}

/// A CSS outer box-shadow: a blurred, spread and offset copy of the circle, drawn only outside it
/// (CSS never paints an outer shadow under the box), so the inside of a ring stays clear.
private struct OutsideGlow: View {
    let diameter: CGFloat
    let color: Color
    let blur: CGFloat
    let spread: CGFloat
    let y: CGFloat

    var body: some View {
        // room for the blur on every side, and the offset
        let canvas = diameter + 4 * blur + 2 * abs(y) // literal-ok: geometry
        let shadow = diameter + 2 * spread // literal-ok: geometry
        Circle()
            .fill(color)
            .frame(width: shadow, height: shadow)
            .offset(y: y)
            .blur(radius: blur)
            .frame(width: canvas, height: canvas)
            .mask {
                Rectangle()
                    .overlay {
                        Circle()
                            .frame(width: diameter, height: diameter)
                            .blendMode(.destinationOut)
                    }
                    .compositingGroup()
            }
            .allowsHitTesting(false)
    }
}
