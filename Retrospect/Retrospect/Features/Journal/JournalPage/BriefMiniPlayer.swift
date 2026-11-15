import SwiftUI

extension EnvironmentValues {
    @Entry var briefShapeNamespace: Namespace.ID?
}

/// The shared mini's thumb and well bounds, so the departing card lands in their places.
struct BriefMiniGeometry: View {
    var body: some View {
        HStack(spacing: RDimension.space0) {
            Color.clear
                .frame(width: RDimension.sizeControlDefault, height: RDimension.sizeControlDefault)
                .briefShapePart("thumb")
            Spacer(minLength: RDimension.space0)
            Color.clear
                .frame(width: RDimension.sizeControlDefault, height: RDimension.sizeControlDefault)
                .briefShapePart("play")
        }
        .padding(.horizontal, RDimension.space2)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

extension View {
    func briefShapePart(_ id: String) -> some View {
        modifier(BriefShapePart(id: id))
    }
}

private struct BriefShapePart: ViewModifier {
    let id: String
    @Environment(\.briefShapeNamespace) private var namespace
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        if let namespace, !reduceMotion {
            content.matchedGeometryEffect(id: id, in: namespace, properties: .frame)
        } else {
            content
        }
    }
}

/// Today's brief in the journal slot. A missing live hold resumes from the person's record.
struct BriefMiniContent: Equatable {
    let title: String
    let subline: String
    let phase: RMiniPlayer.Phase
    let progress: Double
    let minutesLeft: Int

    var spoken: String {
        "now playing, " + title + ", " + String(minutesLeft) + (minutesLeft == 1 ? " minute left" : " minutes left")
    }

    static func make(
        record: Flows.BriefShapeRecord?,
        player: Flows.PlaybackState?,
        position: Double,
        duration: Double?
    ) -> Self {
        let seconds = player == nil ? record?.positionSeconds ?? 0 : position
        let length = (player == nil ? record?.durationSeconds : duration) ?? 0
        let remaining = max(0, length - seconds)
        let minutes = remaining.isFinite ? Int(remaining / 60) : 0
        let phase: RMiniPlayer.Phase = switch player {
        case .playing: .playing
        case .buffering: .buffering
        case .failed, .offline: .failed
        default: .paused
        }
        let line = String(minutes) + " min left"
        return Self(
            title: "today's brief",
            subline: phase == .failed ? RMiniPlayer.failedLine : (phase == .paused ? "paused · " : "") + line,
            phase: phase,
            progress: length > 0 && seconds.isFinite && length.isFinite ? min(max(seconds / length, 0), 1) : 0,
            minutesLeft: minutes
        )
    }
}

@MainActor
extension JournalViewModel {
    func resumeShapePosition(_ playback: any Flows.Playback, duration: Double, replay: Bool) {
        let length = playback.duration ?? duration
        if !replay, let saved = record?.positionSeconds, saved > 0, saved < length {
            playback.seek(to: saved)
        }
    }

    var shape: Flows.BriefShape {
        guard shapes != nil, let brief else { return .big }
        switch player?.state {
        case .buffering, .playing: return .mini
        default: return Flows.BriefShape.resolve(record?.briefID == brief.id ? record : nil, now: Date())
        }
    }

    /// The brief docks as the 56 pt pinned reminder (change 55, option 2 · F168 F169): once it has been seen
    /// enough (compact) or heard (done), when the thread scrolls, when it all fits, and while you type (the
    /// writing page open, or words in the box). On play it becomes the bottom mini player and the slot empties (F274, `briefSlot`).
    var briefCollapsed: Bool {
        shape == .compact || shape == .done || collapsed || threadFits || typing
    }

    /// F274: what the one player holds now, the single answer the shell's bottom mini player shows from.
    var nowPlaying: Bool {
        NowPlayingSurface.isNowPlaying(item: playback?.item, state: playback?.state ?? .idle)
    }

    /// What the brief's slot draws (F274): nothing shaped like a player while the bottom mini player shows; playing
    /// today's brief hands it to the bottom and the slot empties.
    var briefSlot: NowPlayingSurface.BriefSlot {
        NowPlayingSurface.briefSlot(
            shape: shape, docked: briefCollapsed,
            briefHeld: player.map { $0.state != .idle } ?? false, nowPlaying: nowPlaying
        )
    }

    /// You are writing: the page is open, the box holds words, or the keyboard is up for it.
    var typing: Bool {
        isWriting || !draft.isEmpty || composing
    }

    var briefMini: BriefMiniContent {
        BriefMiniContent.make(
            record: record?.briefID == brief?.id ? record : nil,
            player: player?.state, position: playback?.position ?? 0,
            duration: player == nil ? nil : playback?.duration ?? brief?.audio?.durationSeconds
        )
    }

    /// Reads once per ready id, sharing an in-flight read between the page and a play tap.
    func readShapeRecord() async {
        guard let shapes, let id = brief?.id, recordID != id else { return }
        let task: Task<Flows.BriefShapeRecord?, Never>
        if let reading, reading.id == id {
            task = reading.task
        } else {
            task = Task { await shapes.record(for: id) }
            reading = (id, task)
        }
        let saved = await task.value
        guard brief?.id == id, recordID != id else { return }
        record = saved
        recordID = id
        lookToken = nil
        positionStep = Self.step(saved?.positionSeconds ?? 0)
        previousPlayer = nil
        reading = nil
    }

    func noteLook(token: Int) async {
        await readShapeRecord()
        guard shapes != nil, brief != nil, lookToken != token else { return }
        lookToken = token
        noteShape(.look)
        await flushShapeNotes()
    }

    /// The model reduces immediately; persistence follows in event order, never per player tick.
    func noteShape(_ event: Flows.BriefShapeRecord.Event) {
        guard let shapes, let id = brief?.id, recordID == id else { return }
        record = (record ?? .fresh(briefID: id, at: Date())).applying(event, at: Date())
        let previous = shapeNotes
        shapeNotes = Task {
            await previous?.value
            await shapes.note(event, briefID: id)
        }
    }

    func flushShapeNotes() async {
        await shapeNotes?.value
    }

    private static func step(_ seconds: Double) -> Int {
        seconds.isFinite ? Int(max(0, seconds) / 10) : 0
    }

    func notePosition(force: Bool = false) {
        guard player != nil, let playback else { return }
        let step = Self.step(playback.position)
        guard force || step != positionStep else { return }
        positionStep = step
        noteShape(.progressed(seconds: playback.position, duration: playback.duration ?? brief?.audio?.durationSeconds))
    }

    func noteShapePlayback() {
        if shapes != nil, let id = brief?.id, recordID != id {
            Task {
                await readShapeRecord()
                notePlayback()
            }
            return
        }
        let current = player
        if current != previousPlayer {
            switch current?.state {
            case .playing:
                if record?.startedAt == nil {
                    noteShape(.started)
                }
            case .ended:
                noteShape(.ended)
            case .paused:
                if previousPlayer?.id == current?.id {
                    notePosition(force: true)
                }
            default: break
            }
            previousPlayer = current
        }
    }
}
