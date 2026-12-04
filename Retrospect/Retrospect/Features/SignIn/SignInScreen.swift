//
//  SignInScreen.swift
//  PI0: sign in with Apple. The splash for a first-time phone (the promise, then one way in) and
//  "welcome back" for a returning one, from Paper `1F4Q-0` and AC-1 `1GXR-0` (values read from the
//  part generators `p47_signin_returning.py` and the handoff, Paper Desktop being closed). The You map
//  at rest (C38.1, RYouMapRest) sits behind the words, with Paper's orb names on the splash. Live Google appears only
//  with client configuration; the launcher keeps its sample tap.
//  Both looks are the same page (F529: no "new here?"; Continue with Apple or Google decides new or returning):
//  the map centred in the room above, the words anchored on the buttons (F531), the legal line last. A page
//  reached through one of the invite gate's doors keeps "have an invite code?" top-right, the way back to it.
//  No lit object: the Continue with Apple button leads.
//
import SwiftUI

struct SignInScreen: View {
    @Bindable var model: SignInModel
    /// The sample launcher plays a tap on the button as the sign-in (Apple's sheet can't run on invented data).
    var sampleTaps = false
    @Environment(\.rCompactHeight) private var compact
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    /// The home indicator's inset, read from the layout: Paper ends the bottom zone 40 from the screen's
    /// edge, which is this inset plus the rest.
    @State private var bottomInset: CGFloat = 0
    /// The page is taller than the screen (large type): only then does its top edge soften.
    @State private var overflows = false
    /// Audit H2: the terms or privacy page, open in the in-app browser sheet.
    @State private var legalPage: LegalPage?

    /// From xxLarge up the failure line wraps; it then takes layout room instead of floating.
    private var largeType: Bool {
        typeSize >= .xxLarge
    }

    var body: some View {
        ZStack {
            RBrandWash()
            GeometryReader { proxy in
                ScrollView {
                    // at least the screen's height (the splash's spacer anchors the words above the
                    // buttons), and free to grow. At large type the buttons join the page and scroll
                    // with it: pinned, the words ran under them (SE at AX3)
                    VStack(spacing: RDimension.space0) {
                        // change 57: at large type the buttons join the page, so the splash composes in its own height
                        page(height: largeType ? 0 : proxy.size.height)
                        if largeType {
                            Spacer(minLength: RDimension.space6)
                            bottomZone
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: proxy.size.height, alignment: .top)
                }
                .scrollBounceBehavior(.basedOnSize)
                // W10: scrolled up, the title runs under the clock; a soft top edge (no tint: the wash isn't one colour)
                .onScrollGeometryChange(for: Bool.self) { geometry in
                    geometry.contentSize.height > geometry.containerSize.height
                } action: { _, now in
                    overflows = now
                }
                .rProgressiveBlur(.pageTop(tint: nil), active: overflows)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: RDimension.space0) {
            if !largeType {
                bottomZone
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.safeAreaInsets.bottom } action: { bottomInset = $0 }
        .legalPageSheet($legalPage)
        .animation(RMotion.standard(reduceMotion ? RNumber.motionDurationFast : RNumber.motionDurationSlow), value: model.phase)
        // welcome back turning into the splash in place (the sample demo's fresh start): the same crossfade as a phase change
        .animation(RMotion.standard(reduceMotion ? RNumber.motionDurationFast : RNumber.motionDurationSlow), value: model.look)
        // the page is new: VoiceOver starts again on the splash's title
        .onChange(of: model.look) { AccessibilityNotification.ScreenChanged().post() }
        .animation(RMotion.standard(reduceMotion ? RNumber.motionDurationFast : RNumber.motionDurationBase), value: model.isOnline)
        .sensoryFeedback(RHaptic.error, trigger: model.failures)
        // Every failure is said as well as felt (checklist 2), each time, not only the first.
        .rErrorAnnouncement(SignInModel.failureLine, attempt: model.failures)
        .onChange(of: model.phase) { _, phase in
            if phase == .signingIn {
                AccessibilityNotification.Announcement(model.waitLine).post()
            }
        }
        .onChange(of: model.isOnline, initial: true) { _, online in
            if !online {
                AccessibilityNotification.Announcement(SignInModel.offlineReason).post()
            }
        }
        .accessibilityIdentifier("screen.PI0")
    }

    // MARK: Title and line

    private var mapScale: CGFloat {
        // the words keep their room and the map gives it up: 0.78 on SE (build notes), 0.6 at large type
        largeType ? 0.6 : (compact ? 0.78 : 1)
    } // literal-ok: map scales

    /// Splash (Paper `1F4Q-0`): the map from the top of the safe area, the words leading and anchored
    /// above the bottom zone. Welcome back (`1GXR-0`): map then the words, from the top, on the splash's
    /// leading edge (F363, founder 16 Nov: "Everything should be left-aligned").
    /// The failure line floats above the button at normal sizes, so nothing glides when it comes and
    /// goes; at large type it takes its room (and the map shrinks) so it never sits on the words.
    private func page(height: CGFloat) -> some View {
        looks(height: height)
            // f191, change 39: reached through one of the gate's doors, every look and size keeps a way back to the code boxes
            .overlay(alignment: .topTrailing) { backToCodeLink }
    }

    /// "have an invite code?", top-right under the status bar, only on a page opened from the invite gate.
    @ViewBuilder private var backToCodeLink: some View {
        if model.offersBackToCode {
            Button(SignInModel.backToCode) { model.backToCode() }
                .rText(.textMdMedium)
                .foregroundStyle(RColor.textLink)
                .frame(minHeight: RDimension.sizeTouchTarget)
                .padding(.horizontal, RDimension.space3)
                .contentShape(Rectangle())
                .rPress(small: true)
                // held while Apple's answer is being checked, as the model holds it
                .disabled(model.phase == .signingIn)
                .accessibilityIdentifier("signin.backToCode")
        }
    }

    @ViewBuilder private func looks(height: CGFloat) -> some View {
        if !largeType {
            anchoredPage(height: height)
        } else if model.look == .splash {
            // Change 57 (F193): the map and the words are one group. The map clears the status bar /
            // Dynamic Island by its own room (founder's safe-area rule, 26 Oct), the gap to the headline
            // is capped, and what's left sits under the words, above the buttons.
            SplashComposition(height: height) {
                RYouMapRest(scale: mapScale, labels: true)
                    .frame(maxWidth: .infinity)
                words
                    .padding(.horizontal, RDimension.spaceScreenMargin)
                    .padding(.bottom, RDimension.space8)
            }
            .rAppear()
        } else {
            VStack(spacing: RDimension.space4) {
                RYouMapRest(scale: mapScale)
                words
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, RDimension.spaceScreenMargin)
            }
            .padding(.top, RDimension.space10)
            .rAppear()
        }
    }

    /// F363: both looks set their words leading, on the screen margin.
    private var words: some View {
        VStack(alignment: .leading, spacing: model.look == .splash ? RDimension.space3 : RDimension.space2) {
            Text(model.title)
                .rText(.inkTitle)
                .foregroundStyle(RColor.textPrimary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
                .modifier(SplashBalance(on: model.look == .splash))
            line
                .modifier(SplashBalance(on: model.look == .splash))
        }
    }

    /// The rest line and the wait share one slot sized for the taller of the two (both are laid
    /// out, hidden), so the title and the mark never move when one becomes the other.
    private var line: some View {
        ZStack(alignment: .topLeading) {
            lineRow(model.restLine, waiting: false).hidden()
            lineRow(model.waitLine, waiting: true).hidden()
            lineRow(model.line, waiting: model.phase == .signingIn)
                .id(model.line)
                .rBlurReplace()
        }
        .accessibilityElement(children: .combine)
    }

    /// Paper AC-1 restoring: the 16 syncing ring, 8 before the words.
    private func lineRow(_ text: String, waiting: Bool) -> some View {
        HStack(spacing: RDimension.space2) {
            if waiting {
                RSpinner(diameter: RDimension.sizeIconSmall)
            }
            Text(text)
                .rText(.body)
                .foregroundStyle(RColor.textSecondary)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Bottom zone

    private var bottomZone: some View {
        VStack(spacing: RDimension.space3) {
            if largeType {
                // at large sizes the line wraps and would float over the words: it takes its room
                failureLine
            }
            RSignInButtons(
                state: model.buttons,
                onRequest: model.prepare,
                onCompletion: { result in Task { await model.appleFinished(result) } },
                onGoogle: googleAction
            )
            #if DEBUG // SampleTap lives in the DEBUG-only launcher
            .overlay(alignment: .top) {
                // over Apple's button only (Google, under it, is a real Button with its own action)
                if sampleTaps, model.buttons == .rest {
                    Color.clear.contentShape(Rectangle())
                        .frame(height: RDimension.sizeControlHero)
                        .onTapGesture { Task { await model.appleFinished(.failure(SampleTap())) } }
                }
            }
            #endif
            // the legal line ends both looks (founder 27 Oct: kept on welcome back too, over Paper's AC-1)
            // audit H2: "terms" and "privacy" open their pages once the site is set (LegalLinks)
            Text(SignInModel.legalLine(LegalLinks.main))
                .rText(.metaLine) // Paper `1F53-0`: Geist 12, leading snug, no tracking
                .foregroundStyle(RColor.textLabel)
                .tint(RColor.textLabel)
                // in the app, never out to Safari, and held while Apple's answer is checked (as the back-to-code link is)
                .environment(\.openURL, OpenURLAction { url in
                    if model.phase != .signingIn {
                        legalPage = LegalPage(url: url)
                    }
                    return .handled
                })
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .overlay(alignment: .top) {
            // The failure line floats above the button without taking layout space, so the words
            // and the button hold still when it comes and goes (QA task 4).
            if !largeType {
                Color.clear.frame(height: RDimension.space0).overlay(alignment: .bottom) { failureLine.offset(y: -RDimension.space3) }
            }
        }
        .padding(.horizontal, RDimension.spaceScreenMargin)
        // Paper `1F52-0`: the zone ends 40 from the screen's edge (34 home indicator + 6 on a 17 Pro);
        // SE, short and with no indicator, keeps 16
        .padding(.bottom, compact ? RDimension.space4 : max(RDimension.space10 - bottomInset, RDimension.space1))
    }

    /// The launcher keeps its sample Google tap without needing live configuration.
    static func offersGoogle(sampleTaps: Bool) -> Bool {
        #if DEBUG
        sampleTaps
        #else
        false
        #endif
    }

    /// What the Google button does here, or nil when it isn't there.
    var googleAction: (() -> Void)? {
        #if DEBUG
        if Self.offersGoogle(sampleTaps: sampleTaps) {
            return { [model] in Task { await Self.sampleGoogle(model) } }
        }
        #endif
        guard model.offersGoogle else { return nil }
        return { [model] in Task { await model.googleStarted() } }
    }

    #if DEBUG
    /// The sample Google tap: the same sample sign-in as the Apple tap, once, from rest only.
    static func sampleGoogle(_ model: SignInModel) async {
        guard model.buttons == .rest else { return }
        await model.appleFinished(.failure(SampleTap()))
    }
    #endif

    @ViewBuilder private var failureLine: some View {
        if let failure = model.failure {
            HStack(alignment: .firstTextBaseline, spacing: RDimension.space2) {
                // F364: the mark sits on the middle of the first line's capitals, wrapped or not
                RSymbol(name: "exclamationmark.circle", size: .small, tint: RColor.statusDanger, arrives: true)
                    .rOnFirstLine(of: .textMd)
                Text(failure)
                    .rText(.textMd)
                    .foregroundStyle(RColor.textSecondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // F363: on the page's leading edge, like the words above it
            .frame(maxWidth: .infinity, alignment: .leading)
            .rBlurReplace()
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("signin.failure")
        }
    }
}

/// The splash sets its words balanced (Paper `1F5H-0`, `1F5G-0`: `text-wrap: balance`); welcome back
/// keeps the plain wrap until its own pass.
private struct SplashBalance: ViewModifier {
    let on: Bool

    func body(content: Content) -> some View {
        if on {
            content.rBalancedLines()
        } else {
            content
        }
    }
}

// MARK: - Splash composition (change 57)

/// The splash's map and words as one composed group in a given height (change 57; F314, founder 16 Nov: "the
/// illustration should be lower, and the text should be higher"). The map and the headline sit close (the map
/// carries its own air around its rings), and the room left is shared equally above the map and under the
/// words, so the group stands balanced between the status bar and the buttons instead of the map riding high
/// with a hole under it. Small phones share the two minimums.
struct SplashComposition: SwiftUI.Layout {
    var height: CGFloat

    static let topMin = RDimension.space6
    static let gapMin = RDimension.space2
    static let gapMax = RDimension.space4

    struct Split: Equatable {
        var top: CGFloat
        var gap: CGFloat
        var bottom: CGFloat
    }

    static func split(free: CGFloat) -> Split {
        guard free > 0 else { return Split(top: 0, gap: 0, bottom: 0) }
        let floor = topMin + gapMin
        guard free > floor else {
            return Split(top: free * topMin / floor, gap: free * gapMin / floor, bottom: 0)
        }
        let share = (free - floor) / 3 // literal-ok: three equal shares (top, gap, bottom) until the gap is full
        let gap = min(gapMax, gapMin + share)
        // what the gap leaves is the group's margin: the same above the map and under the words, never less
        // above than the map's clearance
        let top = max(topMin, (free - gap) / 2) // literal-ok: half each, above and below
        return Split(top: top, gap: gap, bottom: free - top - gap)
    }

    private func heights(_ subviews: LayoutSubviews, width: CGFloat?) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let content = heights(subviews, width: width).reduce(0, +)
        return CGSize(width: width, height: max(height, content))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: LayoutSubviews, cache _: inout ()) {
        let sizes = heights(subviews, width: bounds.width)
        let split = Self.split(free: bounds.height - sizes.reduce(0, +))
        var y = bounds.minY + split.top
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: sizes[index]))
            y += sizes[index] + split.gap
        }
    }
}

extension SignInScreen {
    /// F531 (founder, 2 Dec, picked "2 · anchored" over today's): the words sit on the buttons and the map is
    /// centred in the room above them. Before, the map and the words stacked from the top and the slack fell
    /// between the words and the buttons, so the title floated away from the action it names ("too much space
    /// between the buttons and the image … really awkward"). Both looks; large type keeps its scrolling page.
    func anchoredPage(height: CGFloat) -> some View {
        AnchoredComposition(height: height) {
            RYouMapRest(scale: mapScale, labels: model.look == .splash)
                .frame(maxWidth: .infinity)
            words
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, RDimension.spaceScreenMargin)
                .padding(.bottom, RDimension.space8)
        }
        .rAppear()
    }
}

/// F531's anchored page as a layout: the map, then the words. The words end at the bottom (on the buttons) and
/// the map is centred in the room above them. In a given height it fills exactly that; when the map and the
/// words need more than the screen has (a short phone at Large or xLarge type, a two-line title) it grows to
/// what they need, so the page scrolls instead of the words spilling under the buttons.
struct AnchoredComposition: SwiftUI.Layout {
    var height: CGFloat

    /// The least room above the map, and between the map and the words.
    static let topMin = RDimension.space4
    static let gapMin = RDimension.space6

    struct Split: Equatable {
        var top: CGFloat
        var gap: CGFloat
    }

    /// Shares the room the map and the words leave: half above the map and half under it, so the map is centred;
    /// with little room the gap to the words keeps its minimum first, then the top its own.
    static func split(free: CGFloat) -> Split {
        let gap = max(gapMin, free / 2) // literal-ok: half each, above and below the map
        return Split(top: max(topMin, free - gap), gap: gap)
    }

    /// The height the page takes: the screen's, or what the map and the words need with their minimum room.
    static func fitted(height: CGFloat, content: CGFloat) -> CGFloat {
        max(height, content + topMin + gapMin)
    }

    private func heights(_ subviews: LayoutSubviews, width: CGFloat?) -> [CGFloat] {
        subviews.map { $0.sizeThatFits(ProposedViewSize(width: width, height: nil)).height }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: LayoutSubviews, cache _: inout ()) -> CGSize {
        let width = proposal.width ?? subviews.map { $0.sizeThatFits(.unspecified).width }.max() ?? 0
        let content = heights(subviews, width: width).reduce(0, +)
        return CGSize(width: width, height: Self.fitted(height: height, content: content))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: LayoutSubviews, cache _: inout ()) {
        let sizes = heights(subviews, width: bounds.width)
        let split = Self.split(free: bounds.height - sizes.reduce(0, +))
        var y = bounds.minY + split.top
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX, y: y), anchor: .topLeading, proposal: ProposedViewSize(width: bounds.width, height: sizes[index]))
            y += sizes[index] + split.gap
        }
    }
}
