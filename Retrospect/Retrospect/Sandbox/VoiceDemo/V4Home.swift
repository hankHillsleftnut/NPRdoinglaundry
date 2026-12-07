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
    /// T1 A, C1: what he typed into an earlier session (and Retro's answers), kept for the next time it opens.
    @State private var added: [String: [V4Run.Turn]] = [:]
    @State private var jotting = false
    @State private var lastRun: V4Run?
    /// C3 A: set to fly the open page home from rest (the grid button, stop).
    @State private var closeNow = false
    /// Where each tile sits on screen, for the page to land in (a plain reference: scrolling never redraws the page).
    @State private var tileFrames = V4TileFrames()
    /// The grid goes back to its top under the page as a session is saved, so the new top tile is on screen (C1, B7).
    @State private var gridTop = ScrollPosition(edge: .top)
    /// S4 A: the blank tile a new journal is born in. It becomes the saved session, or folds away if nothing was said.
    @State private var blank: V4Session?
    /// N39: times he has opened the ready session (listening counts as being in it).
    @State private var readyVisits = 0
    @Environment(\.rShellTabEdge) private var shellTabEdge
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// O2 B: the shell's pill at the foot (nil under any other look).
    @Environment(\.shellFootInput) private var foot
    /// N32: the room under the page's end where the shell's tab bar sits (0 outside the shell).
    @Environment(\.shellBarRoom) private var barRoom

    var body: some View {
        VStack(spacing: RDimension.space0) {
            RTopBar(variant: .title(title: "sessions", trailing: .none, collapse: titleCollapse))
                .zIndex(1)
            scroll
        }
        .shellPageCanvas()
        .overlay(alignment: .bottom) {
            // N26: in 76 A the tiles are gone by the bar's top edge (the session page's curve), so no title shows
            // under the bar or in the gap beside its well
            LinearGradient(stops: V4Corner.one
                ? [.init(color: V4Look.canvas.opacity(0), location: 0), .init(color: V4Look.canvas.opacity(0.92), location: 0.55), .init(color: V4Look.canvas, location: 1)]
                : [.init(color: V4Look.canvas.opacity(0), location: 0), .init(color: V4Look.canvas.opacity(0.9), location: 1)],
                startPoint: .top, endPoint: .bottom)
                .frame(height: V4Corner.one ? V4Look.footFadeRest : V4Look.gridFootFade)
                // N32 ("this bottom area ... so broken"): the tiles run on past the page's end (the scroll is not
                // clipped, for their shadows) and showed as blurred blobs under the tab labels, below a hard seam
                // where this fade stopped. In 76 A the fade carries on as solid canvas through the bar's room
                .overlay(alignment: .bottom) {
                    if V4Corner.one {
                        V4Look.canvas.frame(height: barRoom).offset(y: barRoom)
                    }
                }
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            V4ComposeBar(placeholder: "new journal", lit: "plus", jotting: $jotting) { openFresh() }
                .litCircle(frame: { tileFrames.byID[Self.lit] = $0 }, out: opening?.id == Self.lit && saving == nil)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tileFrames.byID["fresh"] = $0 }
                // O2 B: the shell's pill at the foot is this bar (it sits on the same frame). This one keeps its
                // place, so a new journal with nothing in it still lands back in the bar, and steps out
                .opacity(foot == nil ? 1 : 0)
                .allowsHitTesting(foot == nil)
                .accessibilityHidden(foot != nil)
                .padding(.horizontal, V4Look.gutter)
                .padding(.bottom, V4Look.barLift)
        }
        .onAppear(perform: registerFoot)
        .onChange(of: reduceMotion) { _, _ in registerFoot() }
        // C3 A: the page is its own layer over the grid (no system zoom): it opens out of its tile and is thrown back in
        .fullScreenCover(item: $opening, onDismiss: ended) { opening in
            V4ThrowHost(target: { target(opening.id) }, closing: { closing(opening) }, closeNow: $closeNow, caught: caught, landed: landed) { lifted, atTop in
                V4SessionPage(run: opening.run, startWith: opening.way, lifted: lifted, atTop: atTop) { closeNow = true }
            }
            .presentationBackground(.clear)
        }
        .accessibilityIdentifier("sessions")
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: V4Look.group) {
                V4ReadyCard(session: V4.ready, done: readyDone, progress: readyProgress) { if !readyDone { open(V4.ready, .read) } }
                    .v4ThrowSlot(V4.ready.id, open: hidden, frames: tileFrames)
                VStack(alignment: .leading, spacing: V4Look.pair) {
                    Text("earlier")
                        .font(V4Look.geist(12, .medium))
                        .tracking(0.2)
                        .foregroundStyle(V4Look.label)
                        .frame(height: V4Look.labelLine, alignment: .bottomLeading)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: V4Look.gap), GridItem(.flexible(), spacing: V4Look.gap)], spacing: V4Look.gap) {
                        ForEach(tiles) { session in
                            V4Tile(session: session, recapIn: recapped.contains(session.id)) { open(session, nil) }
                                .v4ThrowSlot(session.id, open: hidden, frames: tileFrames)
                                // S4 A rule 21: a blank tile nothing was said in folds away (0.92, 200 ms); the grid
                                // closes up on the transaction's own spring
                                .transition(.asymmetric(insertion: .opacity, removal: .scale(scale: V4Look.foldScale).combined(with: .opacity)
                                        .animation(reduceMotion ? nil : RMotion.standard(V4Look.foldTime))))
                        }
                    }
                }
            }
            .padding(.horizontal, V4Look.gutter)
            .padding(.top, REdgeAnchor.firstRowRest)
            .padding(.bottom, V4Look.barHeight + V4Look.barLift + V4Look.section)
        }
        .scrollClipDisabled()
        .scrollPosition($gridTop)
        .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, y in tileFrames.scrolled = y }
        .rCollapsesTitle(titleCollapse)
        .rPageEdges(top: .milk)
        // N47: the genie's shader is compiled before the first journal opens
        .task { if V4OpenLook.current == .genie { await V4GenieEffect.warm() } }
    }

    /// O2 B: on the sessions page the shell's pill is a button reading "new journal" (N1.7: nothing is typed on
    /// this page), with the lit plus beside it. Both start a new journal, as this page's own bar does.
    private func registerFoot() {
        foot?.set(ShellFootInput.Entry(
            placeholder: "new journal",
            label: "new journal",
            text: .constant(""),
            submit: { _ in },
            opens: { openFresh() },
            lit: { openFresh() },
            litSymbol: V4PlusLook.current.symbol
        ), for: .podcasts)
    }

    /// N31, N39 ("a more subtle way to signify ... it's already had progress done"): how far into the ready session
    /// he is, once he has talked to it (nil until then). Demo numbers: a quarter for the first exchange and a little
    /// more for each turn after, never full (the session is his to finish). `-DemoReadyProgress 0.4` starts there.
    private var readyProgress: Double? {
        if readyVisits > 0 {
            let turns = added[V4.ready.id]?.count ?? 0
            return min(V4ReadyMark.most, V4ReadyMark.first + V4ReadyMark.perTurn * Double(turns + readyVisits - 1))
        }
        return V4ReadyMark.seeded
    }

    /// Every tile in "earlier": what was saved today first.
    private var tiles: [V4Session] { shelf + V4.earlier }

    /// The slot that's an empty wash: the new tile while the page flies into it, else the card the page came from.
    private var hidden: String? { saving?.id ?? opening?.id }

    private func open(_ session: V4Session?, _ way: V4.Way?, from id: String? = nil) {
        let run = V4Run(session: session, kept: session.flatMap { added[$0.id] } ?? [])
        lastRun = run
        closeNow = false
        Self.instantly { opening = Opening(id: id ?? session?.id ?? "fresh", run: run, way: way) }
    }

    /// S4 A (round 2 B, kept): a blank tile is born in the first slot of "earlier" (the grid makes room on the sheet
    /// spring), and the page grows out of it 60 ms later. Reduce Motion: the tile is there at once.
    private func openFresh() {
        guard opening == nil else { return }
        // N36 button: the page grows straight out of the lit circle; no blank tile is made
        if V4BornFrom.current == .button {
            open(nil, .fresh, from: Self.lit)
            return
        }
        // a blank tile whose page never opened (a cover the system dropped) goes, so it can't be left on the grid
        if let stale = blank {
            Self.instantly { shelf.removeAll { $0.id == stale.id } }
            blank = nil
        }
        let tile = V4.blank(index: shelf.count)
        Self.instantly { gridTop.scrollTo(edge: .top) }
        if reduceMotion {
            Self.instantly { shelf.insert(tile, at: 0) }
        } else {
            withAnimation(RMotion.sheet) { shelf.insert(tile, at: 0) }
        }
        blank = tile
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(V4Look.bornLead))
            open(nil, .fresh, from: tile.id)
        }
    }

    /// N36: the id a journal grown out of the lit circle opens under (its frame is the circle's).
    static let lit = "lit"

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
        // N36: nothing said, so it goes back into the lit circle it grew out of, the circle's face coming in
        if id == Self.lit, frame != .zero {
            return V4ThrowTarget(frame: frame, face: AnyView(V4LitFace()), radius: min(frame.width, frame.height) / 2)
        }
        if id == V4.ready.id {
            return V4ThrowTarget(frame: frame, face: AnyView(V4ReadyCard(session: V4.ready, progress: readyProgress) {}))
        }
        if let session = tiles.first(where: { $0.id == id }) {
            return V4ThrowTarget(frame: frame == .zero ? Self.fallback : frame, face: AnyView(V4Tile(session: session, recapIn: recapped.contains(id)) {}))
        }
        // a new journal with nothing in it goes back into the bar it came from
        return V4ThrowTarget(frame: frame == .zero ? Self.fallback : frame, face: AnyView(Color.clear.v4ComposeSurface()))
    }

    /// A tile-sized spot in the middle of the screen, for a frame that was never reported (F3: a cell not yet drawn),
    /// so a page never flies to the screen's corner.
    static var fallback: CGRect {
        let window = V4ThrowHost<EmptyView>.windowSize ?? .zero
        let width = (window.width - 2 * V4Look.gutter - V4Look.gap) / 2
        return CGRect(x: (window.width - width) / 2, y: (window.height - V4Look.tileHeight) / 2, width: width, height: V4Look.tileHeight)
    }

    /// S1 A: the page starts home. A ready session or a new journal with something of his in it is saved: the
    /// tiles move one slot over (so the new top slot opens before the page arrives) and the page lands in that slot.
    /// An earlier session goes back into its own tile; with nothing said, back where it came from.
    private func closing(_ opening: Opening) {
        let run = opening.run
        // a throw or the quiet stop closes before stop() runs: his unsent typed words go in first, so they count
        // as something said and are in the saved tile ("a throw closes and saves the session")
        run.keepDraft()
        // N22: talking to the session made for him adds to that session; it is not a new one. The page goes back
        // into the ready card and what was said stays with it (ended() keeps it). -DemoReadySave tile: S1 A as graded
        let readyMakesTile = V4ReadySave.current == .tile
        guard saving == nil, run.heSaidSomething,
              (readyMakesTile && opening.id == V4.ready.id) || opening.id == "fresh" || opening.id == Self.lit || opening.id == blank?.id else { return }
        let session = V4.saved(from: run, index: shelf.count)
        // S4 A: a new journal was born in its own blank tile, so it lands there and the tile becomes the saved session
        // in place (nothing moves; the slot stays a wash until the page lands)
        if let blank, opening.id == blank.id, let slot = shelf.firstIndex(of: blank) {
            savingFrame = tileFrames.byID[blank.id].map { $0.offsetBy(dx: 0, dy: tileFrames.scrolled) } ?? Self.fallback
            Self.instantly { gridTop.scrollTo(edge: .top) }
            saving = session
            Self.instantly { shelf[slot] = session }
            return
        }
        // the new top slot is where the first tile will be with the grid at its top: the grid goes back up under the
        // full page (nobody sees it move), so the landing is on screen however far down he was (C1, B7)
        let scrolled = tileFrames.scrolled
        savingFrame = tiles.first.flatMap { tileFrames.byID[$0.id] }.map { $0.offsetBy(dx: 0, dy: scrolled) } ?? Self.fallback
        Self.instantly { gridTop.scrollTo(edge: .top) }
        saving = session
        // the tiles make room on the page's own shrink spring: one beat, so they open the slot as the page arrives
        // (Reduce Motion: no move; the new slot is there at once, a wash until the page lands)
        if reduceMotion {
            Self.instantly { shelf.insert(session, at: 0) }
        } else {
            withAnimation(RMotion.throwShrink) { shelf.insert(session, at: 0) }
        }
        if opening.id == V4.ready.id {
            // under the page, so "smaller mornings" is never drawn twice
            withAnimation(RMotion.standard(RNumber.motionDurationSlow)) { readyDone = true }
        }
    }

    /// B3: a throw home was caught mid-flight, so the page is open again: the save it started is undone.
    private func caught() {
        guard let session = saving else { return }
        saving = nil
        // S4 A: the blank tile it was born in comes back
        if let blank, let slot = shelf.firstIndex(of: session) {
            Self.instantly { shelf[slot] = blank }
            return
        }
        if reduceMotion {
            Self.instantly { shelf.removeAll { $0.id == session.id } }
        } else {
            withAnimation(RMotion.throwShrink) { shelf.removeAll { $0.id == session.id } }
        }
        if readyDone, session.title == V4.ready.title {
            withAnimation(RMotion.standard(RNumber.motionDurationSlow)) { readyDone = false }
        }
    }

    /// The page has landed: the cover goes, the new tile shows its face, and its recap whooshes in.
    private func landed() {
        let session = saving
        let from = opening?.id
        // one transaction: the cover goes and the new tile shows in the same frame
        Self.instantly {
            opening = nil
            saving = nil
        }
        // S4 A rule 21: nothing was said, so the blank tile it landed in folds away and the grid closes up
        if session == nil, let tile = blank, from == tile.id {
            if reduceMotion {
                Self.instantly { shelf.removeAll { $0.id == tile.id } }
            } else {
                withAnimation(RMotion.sheet) { shelf.removeAll { $0.id == tile.id } }
            }
        }
        blank = nil
        guard let session else { return }
        withAnimation(V4Whoosh.animation(reduceMotion: reduceMotion)) { _ = recapped.insert(session.id) }
    }

    /// The cover is gone: the session ends (stop, the quiet stop and a throw all come here). No toast: the tile is
    /// the confirmation.
    private func ended() {
        lastRun?.stop()
        if lastRun?.session?.id == V4.ready.id { readyVisits += 1 }
        // what he typed into an earlier session stays with it (stop has written out Retro's answers first)
        if let run = lastRun, let id = run.session?.id, id != V4.ready.id || V4ReadySave.current == .keep, !run.written.isEmpty {
            added[id] = run.written
        }
        lastRun = nil
    }
}

/// N22: what talking to the ready session does when it ends. keep (default): it is added to that session and the
/// page goes back into the ready card. tile: S1 A as first built (a new tile at the top, the card turns to tomorrow).
enum V4ReadySave: String {
    case keep, tile

    static let current: V4ReadySave = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-DemoReadySave"), index + 1 < args.count else { return .keep }
        return V4ReadySave(rawValue: args[index + 1]) ?? .keep
    }()
}

/// The new session, ready: the media card at 180.
struct V4ReadyCard: View {
    /// N38: the picture has no frame of card around it.
    /// N44: under E only in dark.
    @Environment(\.colorScheme) private var scheme
    /// N48: `-DemoReadyBare` takes only this card's frame off (the prints in the tiles keep theirs).
    private var bare: Bool { V4PrintLook.current.resolved(dark: scheme == .dark) == .bare || V4ReadyEyebrow.bareCard }
    let session: V4Session
    /// S1 A: its session was saved, so the card says what's next (placeholder copy until "next" is designed).
    var done = false
    let open: () -> Void

    /// N39: how far into it he is (nil: not started); shown by `-DemoReadyMark`.
    var progress: Double?
    private var mark: V4ReadyMark? { progress == nil || done ? nil : V4ReadyMark.current.shown }

    init(session: V4Session, done: Bool = false, progress: Double? = nil, open: @escaping () -> Void) {
        self.session = session
        self.done = done
        self.progress = progress
        self.open = open
    }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: RDimension.space0) {
                ZStack(alignment: .topLeading) {
                    Group {
                        if let lead = session.lead {
                            V4Picture(scene: lead.scene)
                        } else {
                            GeometryReader { RArtwork(recipe: V4Look.art(session.art), width: $0.size.width, height: $0.size.height) }
                        }
                    }
                    LinearGradient(stops: [.init(color: V4Look.scrim.opacity(0.26), location: 0), .init(color: .clear, location: 0.34), .init(color: .clear, location: 0.66), .init(color: V4Look.scrim.opacity(0.26), location: 1)], startPoint: .top, endPoint: .bottom)
                        .opacity(0.6)
                    if mark == .thread, let progress {
                        V4ReadyThread(progress: progress)
                            .frame(maxHeight: .infinity, alignment: .bottom)
                    }
                    HStack(spacing: V4Look.pair) {
                        Group {
                            if mark == .ring, let progress {
                                V4ReadyRing(progress: progress)
                            } else {
                                Circle().fill(V4Look.newDot)
                            }
                        }
                        // B: the ring is a little larger than the dot so its fill can be read (10 pt)
                        .frame(width: mark == .ring ? V4Look.newDotSize + 3 : V4Look.newDotSize, height: mark == .ring ? V4Look.newDotSize + 3 : V4Look.newDotSize)
                        .opacity(done ? 0 : 1)
                        // N39: once he has been in it, it is no longer new
                        Text(done ? "next · tomorrow morning" : mark != nil ? "ready" : "new · ready")
                            .contentTransition(.opacity)
                    }
                    .font(V4Look.geist(12, .medium))
                    .foregroundStyle(RColor.textOnAccent)
                    .shadow(color: V4Look.scrim.opacity(0.18), radius: 1, y: 1)
                    // the eyebrow sits 16 in and 12 down from the card's edge (COMPOSITION 7.1), with the card's 8 frame
                    .padding(.leading, V4ReadyEyebrow.current.leading(bare: bare))
                    .padding(.top, V4ReadyEyebrow.current.top(bare: bare))
                }
                // N38: no frame, the picture runs to the card's top and sides (the card's own top corners)
                .frame(height: V4Look.readyPicture + (bare ? V4Look.pair : 0))
                .clipShape(bare
                    ? AnyShape(UnevenRoundedRectangle(topLeadingRadius: V4Look.tileRadius, topTrailingRadius: V4Look.tileRadius, style: .continuous))
                    : AnyShape(RShape.rect(V4Look.panelRadius)))
                .padding([.top, .horizontal], bare ? -V4Look.pair : 0)
                // turned over, the picture rests at the "dimmed" level: a session that's done, not one that's off
                .opacity(done ? RNumber.opacityPending : 1)
                .overlay(alignment: .bottomTrailing) {
                    V4Well(size: V4Look.playWell, lit: true) { Image(systemName: "play.fill").font(V4Look.symbol(15)) }
                        .overlay { if mark == .arc, let progress { V4ReadyArc(progress: progress) } }
                        .offset(x: -16 - (bare ? V4Look.pair : 0), y: 22)
                        .opacity(done ? 0 : 1)
                }
                ZStack(alignment: .topLeading) {
                    VStack(alignment: .leading, spacing: V4Look.pair) {
                        Text(session.title)
                            .font(V4Look.ink(20))
                            .foregroundStyle(V4Look.text)
                        Text(session.sub ?? session.meta)
                            .font(V4Look.geist(14))
                            .foregroundStyle(V4Look.label)
                    }
                    .opacity(done ? 0 : 1)
                    VStack(alignment: .leading, spacing: V4Look.pair) {
                        Text("tomorrow’s session")
                            .font(V4Look.ink(20))
                            .foregroundStyle(RColor.textSecondary)
                        Text("retro makes it from what you said today")
                            .font(V4Look.geist(14))
                            .foregroundStyle(V4Look.label)
                    }
                    .opacity(done ? 1 : 0)
                }
                // the words start an item gap under the picture (P3: a named level, was 10)
                .padding(.top, V4Look.item)
                .padding(.horizontal, V4Look.pair)
                Spacer(minLength: 0)
            }
            .padding(V4Look.pair)
            .frame(height: V4Look.readyHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v4ReadySurface()
        }
        // A1: turned over, it's a note, not a control: no press, no button, no haptic (flow-coverage)
        .rPress(haptic: RHaptic.press)
        .disabled(done)
        .accessibilityRemoveTraits(done ? .isButton : [])
        .accessibilityLabel(done ? "next: tomorrow’s session. retro makes it from what you said today" : progress != nil ? "\(session.title), ready, started. \(session.sub ?? "")" : "\(session.title), new, ready. \(session.sub ?? "")")
        .accessibilityHint(done ? Text(verbatim: "") : Text("retro reads it to you, and you can talk"))
    }
}

/// N48 ("this is too far at the top left of this card ... we need to be more aware of spacing within that"): where
/// "new · ready" sits in the picture's corner. `-DemoReadyEyebrow today|A|B`.
/// A: mirrors the play button, 16 in from the picture's side and 14 down, clear of the corner's curve.
/// B: on the title's column (8 in from the picture, 16 from the card), dropped to 12 down so it leaves the curve.
enum V4ReadyEyebrow: String {
    case today, mirror = "A", column = "B"
    static let current = Self(rawValue: UserDefaults.standard.string(forKey: "DemoReadyEyebrow") ?? "") ?? .today
    /// N48: the frameless ready card as an alternative (`-DemoReadyBare`), prints keep their frames.
    static let bareCard = ProcessInfo.processInfo.arguments.contains("-DemoReadyBare")

    func leading(bare: Bool) -> CGFloat {
        let frame = bare ? V4Look.pair : 0
        switch self {
        case .today: return V4Look.pair + frame
        case .mirror: return 16 + frame // literal-ok: N48, the play well's own inset from the picture's side
        case .column: return V4Look.pair + frame
        }
    }

    func top(bare: Bool) -> CGFloat {
        let frame = bare ? V4Look.pair : 0
        switch self {
        case .today: return V4Look.inside + frame
        case .mirror: return 14 + frame // literal-ok: N48, clear of the corner's curve with the cap height
        case .column: return V4Look.item + frame
        }
    }
}

/// N31 / N39 ("for the ready card ... a more subtle way to signify like it's already had progress done"; not the
/// word "continued"). Three quiet marks, `-DemoReadyMark today|A|B|C` (default today: no mark). The label drops
/// "new" in all three. Each draws in from nothing on the standard slow curve when it first appears.
enum V4ReadyMark: String {
    case today
    /// A: a hairline along the picture's foot, filled as far as he has got.
    case thread = "A"
    /// B: the blue "new" dot becomes a small ring, filled as far as he has got.
    case ring = "B"
    /// C: a thin arc around the play button, as far as he has got.
    case arc = "C"

    var shown: V4ReadyMark? { self == .today ? nil : self }

    static let first = 0.25
    static let perTurn = 0.08
    static let most = 0.85

    static let current: V4ReadyMark = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-DemoReadyMark"), index + 1 < args.count else { return .today }
        return V4ReadyMark(rawValue: args[index + 1]) ?? .today
    }()

    /// `-DemoReadyProgress 0.4`: the card starts as if he had already been in it (for stills).
    static let seeded: Double? = {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-DemoReadyProgress"), index + 1 < args.count else { return nil }
        return Double(args[index + 1])
    }()
}

/// Draws a progress value in from 0 the first time it shows (Reduce Motion: there at once). The marks are shapes
/// whose `trim` SwiftUI animates itself, so only the number changes.
private struct V4Drawn<Mark: View>: View {
    let progress: Double
    @ViewBuilder let mark: (Double) -> Mark
    @State private var shown = 0.0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        mark(shown)
            .task(id: progress) {
                if reduceMotion { shown = progress; return }
                try? await Task.sleep(for: .seconds(0.25))
                withAnimation(RMotion.standard(RNumber.motionDurationSlow)) { shown = progress }
            }
    }
}

/// A: the thread at the picture's foot: a 2 pt track in white at 0.22, the part he has done in white at 0.9.
struct V4ReadyThread: View {
    let progress: Double
    var body: some View {
        V4Drawn(progress: progress) { p in
            ZStack {
                Capsule().fill(Color.white.opacity(0.22)) // literal-ok: a track on the picture
                V4Line().trim(from: 0, to: p).stroke(Color.white.opacity(0.9), lineWidth: 2) // literal-ok: the done part, 2 pt
            }
        }
        .frame(height: 2) // literal-ok: hairline thread, 2 pt
        .allowsHitTesting(false)
    }
}

/// A straight line across the middle of its frame (A's thread).
private struct V4Line: Shape {
    func path(in rect: CGRect) -> Path {
        Path { $0.move(to: CGPoint(x: rect.minX, y: rect.midY)); $0.addLine(to: CGPoint(x: rect.maxX, y: rect.midY)) }
    }
}

/// B: the "new" dot as a ring: a 1.5 pt track in white at 0.45, the done part in the dot's blue.
struct V4ReadyRing: View {
    let progress: Double
    var body: some View {
        V4Drawn(progress: progress) { p in
            ZStack {
                Circle().stroke(Color.white.opacity(0.45), lineWidth: 1.5) // literal-ok: ring track on the picture
                Circle().trim(from: 0, to: p).stroke(V4Look.newDot, style: StrokeStyle(lineWidth: 1.5, lineCap: .round)).rotationEffect(.degrees(-90)) // literal-ok: ring 1.5
            }
        }
    }
}

/// C: a 2 pt arc 3 pt outside the play button, in the dot's blue, from the top clockwise.
struct V4ReadyArc: View {
    let progress: Double
    var body: some View {
        V4Drawn(progress: progress) { p in
            Circle().trim(from: 0, to: p)
                .stroke(V4Look.newDot, style: StrokeStyle(lineWidth: 2, lineCap: .round)) // literal-ok: arc 2
                .rotationEffect(.degrees(-90))
                .padding(-5) // literal-ok: 3 pt clear of the well plus half the stroke
        }
        .allowsHitTesting(false)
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
            VStack(alignment: .leading, spacing: RDimension.space0) {
                // S4 A: a blank tile is paper with nothing on it yet
                V4Fan(session: session)
                    .opacity(session.isBlank ? 0 : 1)
                    .frame(height: V4Look.tileHero)
                Text(session.title)
                    .font(V4Look.ink(16))
                    .lineSpacing(V4Look.inkSpacing(16, 18.4))
                    .foregroundStyle(V4Look.text)
                    .lineLimit(session.recap == nil ? 2 : 1)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, V4Look.inside + V4Look.optical)
                if let recap = session.recap {
                    Text(recap)
                        .font(V4Look.serif(11))
                        .foregroundStyle(V4Look.text)
                        .lineLimit(1)
                        .padding(.top, V4Look.optical)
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
            // E2: the tile grows with larger text instead of cutting it
            .frame(minHeight: V4Look.tileHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .v4TileSurface()
        }
        .rPress(haptic: RHaptic.press)
        .accessibilityLabel("\(session.title)\(session.recap.map { ", \($0)" } ?? ""), \(session.day) \(session.time), \(session.minutes) minutes")
    }
}

/// Up to three prints, fanned: the first in front, the others turned out behind it (fanSpec: centre 64, 52; 56 × 70).
struct V4Fan: View {
    let session: V4Session
    /// D1: the fanned prints' paper borders follow `-DemoPrint` (today: white in both modes).
    var asked = V4PrintLook.current
    @Environment(\.colorScheme) private var scheme
    /// N44: the look in this mode (E is bare in dark only)
    private var look: V4PrintLook { asked.resolved(dark: scheme == .dark) }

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
                        RArtwork(recipe: V4Look.art(session.art), width: V4Look.printSize.width, height: V4Look.printSize.height)
                    }
                }
                .frame(width: V4Look.printSize.width, height: V4Look.printSize.height)
                .clipShape(RShape.rect(V4Look.printRadius))
                .overlay(RShape.rect(V4Look.printRadius).stroke(look.paper(dark: scheme == .dark), lineWidth: look.framed ? V4Look.printFrame : 0).clipShape(RShape.rect(V4Look.printRadius)))
                .shadow(color: V4Look.printShadow, radius: 3.5, y: 2.5)
                .rotationEffect(.degrees(turn))
                .offset(x: dx - left - 28, y: 52 + dy - 35)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// Half the width a 56 × 70 print takes once turned.
    static func halfWidth(_ degrees: Double) -> CGFloat {
        let turn = abs(degrees) * .pi / 180
        return (V4Look.printSize.width * cos(turn) + V4Look.printSize.height * sin(turn)) / 2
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
    /// How far the grid is scrolled down, so a frame can be read as it will be once the grid is back at its top.
    var scrolled: CGFloat = 0
}

extension View {
    /// C3 A: report where this tile sits, and while its page is open show the empty slot (a wash) in its place.
    func v4ThrowSlot(_ id: String, open: String?, frames: V4TileFrames) -> some View {
        onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frames.byID[id] = $0 }
            .opacity(open == id ? 0 : 1)
            .background {
                if open == id {
                    RShape.rect(V4Look.tileRadius).fill(V4Look.underlay)
                }
            }
    }
}
#endif
