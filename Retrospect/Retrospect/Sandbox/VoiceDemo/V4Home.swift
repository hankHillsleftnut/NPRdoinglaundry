//
//  V4Home.swift
//  Retro Demo (DEBUG only): the sessions page, voice journal v4's grid in the podcasts tab (FROZEN: "a sessions
//  page, the podcasts tab reworked"). The new session sits on top, ready (the media card at 180: frame 8, panel
//  radius 12, "new · ready", play on the seam); the earlier ones below in tiles, each with its pictures fanned on
//  white paper. The bar floats 16 above the tab bar: "new journal", the pen, the lit plus.
//  A card opens out into its page and the page is thrown back into it (C3 A, V4Throw); closing ends the session, and the
//  bar says it was saved.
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
    @State private var saved: (title: String, minutes: Int)?
    @State private var jotting = false
    @State private var lastRun: V4Run?
    /// C3 A: set to fly the open page home from rest (the grid button, stop).
    @State private var closeNow = false
    /// Where each tile sits on screen, for the page to land in (a plain reference: scrolling never redraws the page).
    @State private var tileFrames = V4TileFrames()
    @Environment(\.rShellTabEdge) private var shellTabEdge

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
            V4ComposeBar(placeholder: "new journal", lit: "plus", jotting: $jotting, saved: saved) { open(nil, .fresh) }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { tileFrames.byID["fresh"] = $0 }
                .padding(.horizontal, V4Look.gutter)
                .padding(.bottom, 16)
        }
        // C3 A: the page is its own layer over the grid (no system zoom): it opens out of its tile and is thrown back in
        .fullScreenCover(item: $opening, onDismiss: ended) { opening in
            V4ThrowHost(target: target(opening.id), closeNow: $closeNow, landed: { Self.instantly { self.opening = nil } }) { lifted, atTop in
                V4SessionPage(run: opening.run, startWith: opening.way, lifted: lifted, atTop: atTop) { closeNow = true }
            }
            .presentationBackground(.clear)
        }
        .accessibilityIdentifier("sessions")
    }

    private var scroll: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: V4Look.group) {
                V4ReadyCard(session: V4.ready) { open(V4.ready, .read) }
                    .v4ThrowSlot(V4.ready.id, open: opening?.id, frames: tileFrames)
                VStack(alignment: .leading, spacing: V4Look.pair) {
                    Text("earlier")
                        .font(V4Look.geist(12, .medium))
                        .tracking(0.2)
                        .foregroundStyle(V4Look.label)
                        .frame(height: 18, alignment: .bottomLeading)
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: V4Look.gap), GridItem(.flexible(), spacing: V4Look.gap)], spacing: V4Look.gap) {
                        ForEach(V4.earlier) { session in
                            V4Tile(session: session) { open(session, nil) }
                                .v4ThrowSlot(session.id, open: opening?.id, frames: tileFrames)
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
        let frame = tileFrames.byID[id] ?? .zero
        if id == V4.ready.id {
            return V4ThrowTarget(frame: frame, face: AnyView(V4ReadyCard(session: V4.ready) {}))
        }
        if let session = V4.earlier.first(where: { $0.id == id }) {
            return V4ThrowTarget(frame: frame, face: AnyView(V4Tile(session: session) {}))
        }
        return V4ThrowTarget(frame: frame, face: AnyView(Color.clear.rRaised(28)))
    }

    /// Swiped away or stopped: the session ends, and the bar says so for a moment.
    private func ended() {
        guard let last = lastRun else { return }
        let ran = last.elapsed > 1
        last.stop()
        lastRun = nil
        guard ran else { return }
        withAnimation(.easeInOut(duration: 0.3)) { saved = (last.session?.title ?? "new journal", last.minutes) }
        Task {
            try? await Task.sleep(for: .seconds(1.6))
            withAnimation(.easeInOut(duration: 0.3)) { saved = nil }
        }
    }
}

/// The new session, ready: the media card at 180.
struct V4ReadyCard: View {
    let session: V4Session
    let open: () -> Void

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
                        Text("new · ready")
                    }
                    .font(V4Look.geist(12, .medium))
                    .foregroundStyle(.white)
                    .shadow(color: .black.opacity(0.18), radius: 1, y: 1)
                    .padding(.leading, 8)
                    .padding(.top, 4)
                }
                .frame(height: V4Look.readyHeight - 85)
                .clipShape(.rect(cornerRadius: V4Look.panelRadius))
                .overlay(alignment: .bottomTrailing) {
                    V4Well(size: 44) { Image(systemName: "play.fill").font(.system(size: 15)) }
                        .offset(x: -16, y: 22)
                }
                Text(session.title)
                    .font(V4Look.ink(20))
                    .foregroundStyle(V4Look.text)
                    .padding(.top, 10)
                    .padding(.horizontal, 8)
                Text(session.sub ?? session.meta)
                    .font(V4Look.geist(14))
                    .foregroundStyle(V4Look.label)
                    .padding(.top, 6)
                    .padding(.horizontal, 8)
                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(height: V4Look.readyHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rRaised(V4Look.tileRadius)
        }
        .buttonStyle(.plain)
        .rPress(haptic: RHaptic.press)
        .accessibilityLabel("\(session.title), new, ready. \(session.sub ?? "")")
        .accessibilityHint("retro reads it to you, and you can talk")
    }
}

/// An earlier session: its pictures fanned on the paper, the title in ink, the day and length.
struct V4Tile: View {
    let session: V4Session
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 0) {
                V4Fan(session: session)
                    .frame(height: V4Look.tileHero)
                Text(session.title)
                    .font(V4Look.ink(16))
                    .lineSpacing(V4Look.inkSpacing(16, 18.4))
                    .foregroundStyle(V4Look.text)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, 6)
                Text("\(session.day) \(session.time) · \(session.minutes) min")
                    .font(V4Look.geist(12))
                    .foregroundStyle(V4Look.label)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                    .padding(.top, V4Look.inside)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(height: V4Look.tileHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .rRaised(V4Look.tileRadius)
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
                .offset(x: 64 - 16 + dx - 28, y: 52 + dy - 35)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}
#endif

#if DEBUG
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
