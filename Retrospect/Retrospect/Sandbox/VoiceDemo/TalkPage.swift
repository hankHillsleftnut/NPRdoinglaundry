//
//  TalkPage.swift
//  Retro Demo (DEBUG only): the podcasts tab grown into a live voice page. The same bar, scroll, edges and
//  arrival as PodcastsPage (the cards zoom in once per opening of the app, F659), with one new card on top:
//  talk with Retro now. Tapping it zooms into the live session. This week's episode and the earlier ones stay
//  below, on the podcasts sample.
//
#if DEBUG
import SwiftUI

struct TalkPage: View {
    @State private var model = PodcastsModel(data: SamplePodcastsData(scenario: .rest), words: SamplePodcastsData.words)
    @State private var titleCollapse = RTitleProgress()
    @State private var sessionShown = false
    @State private var session = DemoVoiceSession()
    @Namespace private var zoom

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.appRouter) private var router
    @Environment(\.rShellTabEdge) private var shellTabEdge
    @Environment(\.shellTab) private var shellTab
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(title: "talk", trailing: .none, collapse: titleCollapse))
                .rLockArrival(.title)
                .zIndex(1)
            scroll
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .rArrivalReplay(shown: shellTab.isShown, ready: ready)
        }
        .shellPageCanvas()
        .preference(key: LockArrivalStagedKey.self, value: ready && shellTab.isShown)
        .task { await model.load() }
        .fullScreenCover(isPresented: $sessionShown) {
            TalkSessionView(session: session) { sessionShown = false }
                .navigationTransition(.zoom(sourceID: "talk.live", in: zoom))
        }
        .accessibilityIdentifier("talk")
    }

    private var ready: Bool {
        if case .content = model.viewState { return true }
        return false
    }

    private var library: PodcastsContent? {
        if case let .content(library) = model.viewState { return library }
        return nil
    }

    private var scroll: some View {
        let inShell = shellTabEdge != nil
        return GeometryReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: RDimension.space8) {
                    rows
                }
                .padding(.horizontal, RDimension.spaceScreenMargin)
                .padding(.top, REdgeAnchor.firstRowRest)
                .padding(.bottom, RDimension.space8)
            }
            .contentMargins(.bottom, inShell ? 0 : proxy.safeAreaInsets.bottom, for: .scrollContent)
            .scrollClipDisabled()
            .rCollapsesTitle(titleCollapse)
            .rPageEdges()
            .ignoresSafeArea(.container, edges: inShell ? [] : .bottom)
        }
    }

    @ViewBuilder private var rows: some View {
        LiveTalkCard(open: openSession)
            .matchedTransitionSource(id: "talk.live", in: zoom) { source in
                source.clipShape(.rect(cornerRadius: RDimension.radiusCard))
            }
            .rLockArrival(.piece(0))
            .contextMenu {
                Button("forget the openai key", systemImage: "key.slash", role: .destructive) { DemoKeyStore.forget() }
            }
        if let library {
            if let hero = library.hero {
                VStack(alignment: .leading, spacing: RDimension.space2) {
                    RSectionLabel(title: "this week")
                    EpisodeHeroTile(hero: hero, open: PodcastsPage.sheet(for: hero).flatMap(router.presenter))
                }
                .rLockArrival(.piece(1))
            }
            if !library.earlier.isEmpty {
                VStack(alignment: .leading, spacing: RDimension.space2) {
                    RSectionLabel(title: "earlier")
                        .rLockArrival(.piece(2))
                    LazyVGrid(columns: columns, alignment: .leading, spacing: RDimension.space3) {
                        ForEach(Array(library.earlier.enumerated()), id: \.element.id) { index, square in
                            EpisodeSquareTile(square: square, open: PodcastsPage.sheet(for: square).flatMap(router.presenter))
                                .rLockArrival(.piece(3 + index / max(columns.count, 1)))
                        }
                    }
                }
            }
        }
    }

    private func openSession() {
        sessionShown = true
    }

    private var columns: [GridItem] {
        let count = dynamicTypeSize.isAccessibilitySize ? 1 : 2
        return Array(repeating: GridItem(.flexible(), spacing: RDimension.space3, alignment: .top), count: count)
    }
}

/// The card on top: Retro has something to say, now.
private struct LiveTalkCard: View {
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: RDimension.space3) {
                GeometryReader { proxy in
                    ZStack {
                        RArtwork(recipe: RArtworkRecipes.brief, width: proxy.size.width, height: proxy.size.height, cornerRadius: RDimension.radiusPanel)
                        TalkOrb(level: 0.15, speaking: false)
                            .frame(width: 112, height: 112)
                    }
                }
                .frame(height: EpisodeHeroTile.panelHeight)
                .overlay(alignment: .topLeading) {
                    HStack(spacing: 6) {
                        Circle().fill(Color.white).frame(width: 6, height: 6)
                            .modifier(Breathing())
                        Text("live · now")
                    }
                    .rText(.metaLine)
                    .foregroundStyle(Color.white)
                    .padding(RDimension.space3)
                }
                VStack(alignment: .leading, spacing: RDimension.space1) {
                    Text("talk with retro")
                        .rText(.episodeHeroTitle)
                        .foregroundStyle(RColor.textPrimary)
                    Text("retro has something for you: friday's ship date, your saturdays, and a question about sleep.")
                        .rText(.textMd)
                        .foregroundStyle(RColor.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, RDimension.space2)
                .padding(.bottom, RDimension.space2)
            }
            .padding(RDimension.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rRaised(RDimension.radiusCard)
        }
        .buttonStyle(.plain)
        .rPress(haptic: RHaptic.press)
        .accessibilityLabel("talk with retro, live")
        .accessibilityHint("starts a live voice conversation")
    }
}

private struct Breathing: ViewModifier {
    @State private var on = false

    func body(content: Content) -> some View {
        content
            .opacity(on ? 1 : 0.35)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { on = true }
            }
    }
}
#endif
