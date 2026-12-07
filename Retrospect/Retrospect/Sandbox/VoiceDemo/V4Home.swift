//
//  V4Home.swift
//  Retro Demo (DEBUG only): the sessions page, voice journal v4's grid in the podcasts tab (FROZEN: "a sessions
//  page, the podcasts tab reworked"). The new session sits on top, ready (the media card at 180: frame 8, panel
//  radius 12, "new · ready", play on the seam); the earlier ones below in tiles, each with its pictures fanned on
//  white paper. The bar floats 16 above the tab bar: "new journal", the pen, the lit plus.
//  A card opens out into its page and the page is thrown back into it (C3 A, V4Throw). S1 A: every ending is one
//  ending (stop, the quiet stop, a throw, the grid button). A session with something of his in it is saved: "earlier"
//  makes room, the page flies into the new top tile and its recap whooshes in under the title; the ready card turns
//  to what's next. With nothing said it goes back where it came from, and nothing is saved. No toast.
//
#if DEBUG
import SwiftUI

struct TalkPage: View {
    private struct Opening: Identifiable {
        let id: String
        let run: V4Run
        let way: V4.Way?
    }

    @State private var opening: Opening?
    @State private var titleCollapse = RTitleProgress()
    /// S1 A: sessions saved since launch, newest first, above the fixed ones in "earlier".
    @State private var shelf: [V4Session] = []
    /// S1 A: the saved session the page is flying into (its tile is an empty wash until the page lands).
    @State private var saving: V4Session?
    @State private var savingFrame: CGRect = .zero
    /// S1 A: the ready session is saved, so its card says what's next.
    @State private var readyDone = false
    /// S1 A: tiles whose recap has whooshed in.
    @State private var recapped: Set<String> = []
    @State private var jotting = false
    @State private var lastRun: V4Run?
    /// C3 A: set to fly the open page home from rest (the grid button, stop).
    @State private var closeNow = false
    /// Where each tile sits on screen, for the page to land in (a plain reference: scrolling never redraws the page).
    @State private var tileFrames = V4TileFrames()
    @Environment(\.rShellTabEdge) private var shellTabEdge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(title: "sessions", trailing: .none, collapse: titleCollapse))
                .zIndex(1)
            scroll
        }
        .shellPageCanvas()
        .overlay(alignment: .bottom) {
            LinearGradient(colors: [V4Look.canvas.opacity(0), V4Look.canvas.opacity(0.9)], startPoint: .top, endPoint: .bottom)
                .frame(height: 110)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            V4ComposeBar(placeholder: "new journal", lit: "plus", jotting: $jotting) { open(nil, .fresh) }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tileFrames.byID["fresh"] = $0 }
                .padding(.horizontal, V4Look.gutter)
                .padding(.bottom, 16)
        }
        // C3 A: the page is its own layer over the grid (no system zoom): it opens out of its tile and is thrown back in
        .fullScreenCover(item: $opening, onDismiss: ended) { opening in
            V4ThrowHost(target: { target(opening.id) }, closing: { closing(opening) }, closeNow: $closeNow, landed: landed) { lifted, atTop in
                V4SessionPage(run: opening.run, startWith: opening.way, lifted: lifted, atTop: atTop) { closeNow = true }
            }
            .presentationBackground(.clear)
        }
        .accessibilityIdentifier("sessions")
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: V4Look.group) {
                V4ReadyCard(session: V4.ready, done: readyDone) { if !readyDone { open(V4.ready, .read) } }
                    .v4ThrowSlot(V4.ready.id, open: hidden, frames: tileFrames)
                VStack(alignment: .leading, spacing: V4Look.pair) {
                    Text("earlier")
                        .font(V4Look.geist(12, .medium))
                        .tracking(0.2)
                        .foregroundStyle(V4Look.label)
                        .frame(height: 18, alignment: .bottomLeading)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: V4Look.gap), GridItem(.flexible(), spacing: V4Look.gap)], spacing: V4Look.gap) {
                        ForEach(tiles) { session in
                            V4Tile(session: session, recapIn: recapped.contains(session.id)) { open(session, nil) }
                                .v4ThrowSlot(session.id, open: hidden, frames: tileFrames)
                        }
                    }
                }
            }
            .padding(.horizontal, V4Look.gutter)
            .padding(.top, REdgeAnchor.firstRowRest)
            .padding(.bottom, V4Look.barHeight + 16 + V4Look.section)
        }
        .scrollClipDisabled()
        .rCollapsesTitle(titleCollapse)
        .rPageEdges()
    }

    /// Every tile in "earlier": what was saved today first.
    private var tiles: [V4Session] { shelf + V4.earlier }

    /// The slot that's an empty wash: the new tile while the page flies into it, else the card the page came from.
    private var hidden: String? { saving?.id ?? opening?.id }

    private func open(_ session: V4Session?, _ way: V4.Way?) {
        let run = V4Run(session: session)
        lastRun = run
        closeNow = false
        Self.instantly { opening = Opening(id: session?.id ?? "fresh", run: run, way: way) }
    }

    /// The cover comes and goes with no system animation: the page's own springs are the whole move.
    static func instantly(_ change: () -> Void) {
        var transaction = Transaction()
        transaction.disablesAnimations = true
        withTransaction(transaction, change)
    }

    /// The tile a page lands in, and its face. A new journal lands in the bar it came from.
    private func target(_ id: String) -> V4ThrowTarget {
        if let saving {
            return V4ThrowTarget(frame: savingFrame, face: AnyView(V4Tile(session: saving, recapIn: false) {}))
        }
        let frame = tileFrames.byID[id] ?? .zero
        if id == V4.ready.id {
            return V4ThrowTarget(frame: frame, face: AnyView(V4ReadyCard(session: V4.ready) {}))
        }
        if let session = tiles.first(where: { $0.id == id }) {
            return V4ThrowTarget(frame: frame, face: AnyView(V4Tile(session: session, recapIn: recapped.contains(id)) {}))
        }
        return V4ThrowTarget(frame: frame, face: AnyView(Color.clear.rRaised(28)))
    }

    /// S1 A: the page starts home. A ready session or a new journal with something of his in it is saved: the
    /// tiles move one slot over (so the new top slot opens before the page arrives) and the page lands in that slot.
    /// An earlier session goes back into its own tile; with nothing said, back where it came from.
    private func closing(_ opening: Opening) {
        let run = opening.run
        guard saving == nil, run.heSaidSomething, opening.id == V4.ready.id || opening.id == "fresh" else { return }
        // the new top slot is where the first tile is now
        savingFrame = tiles.first.flatMap { tileFrames.byID[$0.id] } ?? .zero
        let session = V4.saved(from: run, index: shelf.count)
        saving = session
        withAnimation(reduceMotion ? .easeInOut(duration: RNumber.motionDurationFast) : RMotion.throwShrink) {
            shelf.insert(session, at: 0)
        }
        if opening.id == V4.ready.id {
            // under the page, so "smaller mornings" is never drawn twice
            withAnimation(.easeInOut(duration: RNumber.motionDurationSlow)) { readyDone = true }
        }
    }

    /// The page has landed: the cover goes, the new tile shows its face, and its recap whooshes in.
    private func landed() {
        let session = saving
        // one transaction: the cover goes and the new tile shows in the same frame
        Self.instantly {
            opening = nil
            saving = nil
        }
        guard let session else { return }
        withAnimation(V4Whoosh.animation(reduceMotion: reduceMotion)) { _ = recapped.insert(session.id) }
    }

    /// The cover is gone: the session ends (stop, the quiet stop and a throw all come here). No toast: the tile is
    /// the confirmation.
    private func ended() {
        lastRun?.stop()
        lastRun = nil
    }
}

/// The new session, ready: the media card at 180.
struct V4ReadyCard: View {
    let session: V4Session
    /// S1 A: its session was saved, so the card says what's next (placeholder copy until "next" is designed).
    var done = false
    let open: () -> Void

    init(session: V4Session, done: Bool = false, open: @escaping () -> Void) {
        self.session = session
        self.done = done
        self.open = open
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                ZStack(alignment: .topLeading) {
                    Group {
                        if let lead = session.lead {
                            V4Picture(scene: lead.scene)
                        } else {
                            GeometryReader { RArtwork(recipe: V4Look.art(session.art), width: $0.size.width, height: $0.size.height) }
                        }
                    }
                    LinearGradient(stops: [.init(color: .black.opacity(0.26), location: 0), .init(color: .clear, location: 0.34), .init(color: .clear, location: 0.66), .init(color: .black.opacity(0.26), location: 1)], startPoint: .top, endPoint: .bottom)
                        .opacity(0.6)
                    HStack(spacing: 6) {
                        Circle().fill(V4Look.newDot).frame(width: 7, height: 7)
                            .opacity(done ? 0 : 1)
                        Text(done ? "next · tomorrow morning" : "new · ready")
                            .contentTransition(.opacity)
                    }
                    .font(V4Look.geist(12, .medium))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                    .padding(.leading, 8)
                    .padding(.top, 4)
                }
                .frame(height: V4Look.readyHeight - 85)
                .clipShape(.rect(cornerRadius: V4Look.panelRadius))
                .opacity(done ? 0.55 : 1)
                .overlay(alignment: .bottomTrailing) {
                    V4Well(size: 44) { Image(systemName: "play.fill").font(.system(size: 15)) }
                        .offset(x: -16, y: 22)
                        .opacity(done ? 0 : 1)
                }
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(session.title)
                            .font(V4Look.ink(20))
                            .foregroundStyle(V4Look.text)
                        Text(session.sub ?? session.meta)
                            .font(V4Look.geist(14))
                            .foregroundStyle(V4Look.label)
                    }
                    .opacity(done ? 0 : 1)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("tomorrow’s session")
                            .font(V4Look.ink(20))
                            .foregroundStyle(V4Look.text.opacity(0.55))
                        Text("retro makes it from what you said today")
                            .font(V4Look.geist(14))
                            .foregroundStyle(V4Look.label)
                    }
                    .opacity(done ? 1 : 0)
                }
                .padding(.top, 10)
                .padding(.horizontal, 8)
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(height: V4Look.readyHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v4ReadySurface()
        }
        .buttonStyle(.plain)
        .rPress(haptic: RHaptic.press)
        .accessibilityLabel(done ? "next: tomorrow’s session. retro makes it from what you said today" : "\(session.title), new, ready. \(session.sub ?? "")")
        .accessibilityHint(done ? "" : "retro reads it to you, and you can talk")
    }
}

/// An earlier session: its pictures fanned on the paper, the title in ink, the day and length.
struct V4Tile: View {
    let session: V4Session
    /// S1 A: the recap line has whooshed in (it starts hidden on a tile that's just landing).
    var recapIn = true
    let open: () -> Void

    init(session: V4Session, recapIn: Bool = true, open: @escaping () -> Void) {
        self.session = session
        self.recapIn = recapIn
        self.open = open
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                V4Fan(session: session)
                    .frame(height: V4Look.tileHero)
                Text(session.title)
                    .font(V4Look.ink(16))
                    .lineSpacing(V4Look.inkSpacing(16, 18.4))
                    .foregroundStyle(V4Look.text)
                    .lineLimit(session.recap == nil ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                if let recap = session.recap {
                    Text(recap)
                        .font(V4Look.serif(11))
                        .foregroundStyle(V4Look.text)
                        .lineLimit(1)
                        .padding(.top, 2)
                        .modifier(V4Whoosh(progress: recapIn ? 1 : 0))
                }
                Text("\(session.day) \(session.time) · \(session.minutes) min")
                    .font(V4Look.geist(12))
                    .foregroundStyle(V4Look.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.top, V4Look.inside)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, V4TileLook.current.inset)
            .frame(height: V4Look.tileHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v4TileSurface()
        }
        .buttonStyle(.plain)
        .rPress(haptic: RHaptic.press)
        .accessibilityLabel("\(session.title), \(session.day) \(session.time), \(session.minutes) minutes")
    }
}

/// Up to three prints, fanned: the first in front, the others turned out behind it (fanSpec: centre 64, 52; 56 × 70).
struct V4Fan: View {
    let session: V4Session

    var body: some View {
        let prints = session.prints
        let slots: [(CGFloat, CGFloat, Double)] = switch prints.count {
        case 0, 1: [(0, 0, -4)]
        case 2: [(10, 0, 6), (-10, 3, -9)]
        default: [(0, 0, -3), (-20, 4, -13), (20, 5, 10)]
        }
        // P3, one text edge (7 Dec): the fan's leftmost turned print starts on the words' edge, not 2–8 pt outside it
        let left = slots.map { $0.0 - Self.halfWidth($0.2) }.min() ?? 0
        ZStack(alignment: .topLeading) {
            ForEach(Array(slots.indices.reversed()), id: \.self) { index in
                let (dx, dy, turn) = slots[index]
                Group {
                    if index < prints.count {
                        V4Picture(scene: prints[index].scene)
                    } else {
                        RArtwork(recipe: V4Look.art(session.art), width: 56, height: 70)
                    }
                }
                .frame(width: 56, height: 70)
                .clipShape(.rect(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(V4Look.paper, lineWidth: 5).clipShape(.rect(cornerRadius: 4)))
                .shadow(color: Color(red: 40 / 255, green: 30 / 255, blue: 20 / 255).opacity(0.24), radius: 3.5, y: 2.5)
                .rotationEffect(.degrees(turn))
                .offset(x: dx - left - 28, y: 52 + dy - 35)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Half the width a 56 × 70 print takes once turned.
    static func halfWidth(_ degrees: Double) -> CGFloat {
        let turn = abs(degrees) * .pi / 180
        return (56 * cos(turn) + 70 * sin(turn)) / 2
    }
}
#endif

#if DEBUG
/// S1 A: the recap arriving on the lock's own whoosh (Loved moment): scale 0.8 → 1, blur 7 → 0, on 0.57 · 1.0,
/// 60 ms after the page lands. Reduce Motion: a 160 ms dissolve.
struct V4Whoosh: ViewModifier, Animatable {
    var progress: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: Double {
        get { progress }
        set { progress = newValue }
    }

    static let delay = 0.06

    static func animation(reduceMotion: Bool) -> Animation {
        RMotion.lockArrival(.line(fromNewest: 0), after: delay, reduceMotion: reduceMotion)
    }

    func body(content: Content) -> some View {
        let look = LockArrivalLook(.line(fromNewest: 0), progress: progress, reduceMotion: reduceMotion)
        content
            .scaleEffect(look.scale, anchor: .leading)
            .opacity(look.opacity)
            .blur(radius: look.blur)
    }
}

/// Tile frames on screen, by session id. Writing it never redraws the grid.
final class V4TileFrames {
    var byID: [String: CGRect] = [:]
}

extension View {
    /// C3 A: report where this tile sits, and while its page is open show the empty slot (a wash) in its place.
    func v4ThrowSlot(_ id: String, open: String?, frames: V4TileFrames) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.byID[id] = $0 }
            .opacity(open == id ? 0 : 1)
            .background {
                if open == id {
                    RoundedRectangle(cornerRadius: V4Look.tileRadius, style: .continuous).fill(V4Look.underlay)
                }
            }
    }
}
#endif
