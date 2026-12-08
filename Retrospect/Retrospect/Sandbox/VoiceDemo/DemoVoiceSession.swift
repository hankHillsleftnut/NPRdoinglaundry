//
//  DemoVoiceSession.swift
//  Retro Demo (DEBUG only): one live conversation with Retro.
//
//  Engine order: GPT-Live (gpt-live-1.1, then gpt-live-1) over its WebSocket with client delegation; if neither
//  starts, OpenAI Realtime (gpt-realtime-2.1, then gpt-realtime). Both get the same
//  instructions (V4.instructions: the sessions and his life, as dummy data). The phone connects to OpenAI directly with the key pasted into the
//  demo: fine for a demo on one phone, never for the real app (the plan routes GPT-Live through our server).
//
//  GPT-Live has no turn events: it is full duplex and yields on its own. The phone groups transcript deltas into
//  lines by speaker, and when she talks over audio that is still queued here, it drops the queue.
//
#if DEBUG
import AVFoundation
import Observation

/// What the audio thread reads: whether to send, and how loud the mic was.
final class DemoMicGate: @unchecked Sendable {
    private let lock = NSLock()
    private var open = false
    private var lastLevel: Float = 0

    func set(open isOpen: Bool) {
        lock.lock()
        open = isOpen
        lock.unlock()
    }

    func pass(level: Float) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        lastLevel = level
        return open
    }

    var level: Float {
        lock.lock()
        defer { lock.unlock() }
        return lastLevel
    }
}

/// Where the audio thread sends mic audio: the open socket and the event that carries it.
final class DemoAudioRoute: @unchecked Sendable {
    private let lock = NSLock()
    private var socket: DemoVoiceSocket?
    private var eventName = "session.input_audio.append"

    func set(_ socket: DemoVoiceSocket?, eventName: String) {
        lock.lock()
        self.socket = socket
        self.eventName = eventName
        lock.unlock()
    }

    func send(_ pcm: Data) {
        lock.lock()
        let socket = socket
        let name = eventName
        lock.unlock()
        socket?.send(["type": name, "audio": pcm.base64EncodedString()])
    }
}

@MainActor @Observable
final class DemoVoiceSession {
    enum Engine: Equatable {
        case live(model: String)
        case realtime(model: String)
        /// The scripted, silent stand-in (DemoVoiceMock), launched with -DemoVoiceMock.
        case mock

        var label: String {
            switch self {
            case let .live(model): model
            case let .realtime(model): "\(model) (fallback)"
            case .mock: "gpt-live-1.1 · mock"
            }
        }

        var isLive: Bool {
            switch self {
            case .live, .mock: true
            case .realtime: false
            }
        }

        static let order: [Engine] = [
            .live(model: "gpt-live-1.1"),
            .live(model: "gpt-live-1"),
            .realtime(model: "gpt-realtime-2.1"),
            .realtime(model: "gpt-realtime"),
        ]
    }

    enum Phase: Equatable { case idle, connecting, listening, hearing, speaking, ended }

    struct Line: Identifiable, Equatable {
        let id = UUID()
        let isRetro: Bool
        var text: String
        var itemID: String?
        let began = Date()
    }

    /// What one session asks of Retro: who it is and what it knows, what it does first, and (for the article)
    /// the text it reads out word for word before anything else.
    struct Brief {
        var instructions: String
        var opener: String
        var readText: String?
    }

    private enum Incoming { case open, message(Data), closed(String, Int?) }

    /// A forgotten session stops itself: both engines bill while open. `-DemoQuietLimit <s>` shortens it for filming.
    static var quietLimit: TimeInterval {
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-DemoQuietLimit"), index + 1 < args.count, let seconds = TimeInterval(args[index + 1]) {
            return seconds
        }
        return 150
    }
    /// S1 A: the last stretch before a quiet stop is shown (the stop button's ring fills), so one touch keeps it going.
    static let quietWarning: TimeInterval = 3
    /// S3 A (his decision, 7 Dec: keep the 150 s stop): after 8 s of quiet the bar settles to "still here". The 8 s is
    /// 05's "~8 s", time to think before anything changes.
    static let settleAfter: TimeInterval = 8
    static let lengthLimit: TimeInterval = 15 * 60

    var phase: Phase = .idle
    var lines: [Line] = []
    /// Retro is reading the article out (the page washes the sentence being read).
    var reading = false
    /// How far through the article the voice is, 0 to 1, by the audio actually heard.
    var readFraction: Double = 0
    var isPaused = false
    var engine: Engine?
    var notice: String?
    /// 0 to 1, for the orb.
    var micLevel: Float = 0
    var retroLevel: Float = 0
    var startedAt: Date?
    /// Engines that failed to start this time, with why (shown small, so the demo is honest about fallbacks).
    private(set) var skipped: [String] = []

    /// The designed conversation the mock plays after the reading (the ready session only).
    var mockScript: [V4.ScriptTurn]?
    private(set) var mock: DemoVoiceMock?
    private let audio = DemoVoiceAudio()
    private let gate = DemoMicGate()
    private let route = DemoAudioRoute()
    private var socket: DemoVoiceSocket?
    private var work: [Task<Void, Never>] = []
    private var run = 0
    private var attempt = 0
    private var started = false
    private var audioRunning = false
    var lastActivity = Date()
    private var lastHeardDelta = Date.distantPast
    private var lastRetroDelta = Date.distantPast
    private var retroItemID: String?
    private var heardSincePlayback = ""
    private var brief = Brief(instructions: "", opener: "")
    private var readHeard = ""
    private var readQuietSince: Date?

    var isRunning: Bool { phase != .idle && phase != .ended }

    /// S1 A: when a quiet stop is coming (inside its last 3 s), nil otherwise.
    var quietEndsAt: Date?
    /// S1 A: the session stopped itself after a quiet stretch (the page then ends it the way stop does).
    var endedQuiet = false
    /// S3 A: quiet for a while: the glow sinks to an ember and the bar reads "still here". Any sound wakes it.
    var settled = false
    /// Bumped by a touch that keeps a quiet session going.
    private(set) var kept = 0

    /// A touch on the page, a pause, a word: the quiet clock starts again.
    func keepGoing() {
        lastActivity = Date()
        quietEndsAt = nil
        settled = false
        kept += 1
    }

    // MARK: Start and stop

    func start(_ brief: Brief) {
        guard !isRunning else { return }
        self.brief = brief
        endedQuiet = false
        quietEndsAt = nil
        settled = false
        if DemoVoiceMock.isOn {
            run += 1
            notice = nil
            lines = []
            isPaused = false
            phase = .connecting
            let mock = DemoVoiceMock(session: self, brief: brief, script: mockScript)
            self.mock = mock
            mock.start()
            return
        }
        guard let key = DemoKeyStore.key else {
            notice = "paste an openai key first."
            return
        }
        run += 1
        let run = run
        phase = .connecting
        notice = nil
        lines = []
        skipped = []
        reading = brief.readText != nil
        readFraction = 0
        readHeard = ""
        readQuietSince = nil
        isPaused = false
        attempt = 0
        work.append(Task {
            guard await AVAudioApplication.requestRecordPermission() else {
                self.fail("the microphone is off for retro demo. turn it on in settings.", run: run)
                return
            }
            guard run == self.run else { return }
            do {
                try self.audio.start { [gate, route] pcm, level in
                    guard gate.pass(level: level) else { return }
                    route.send(pcm)
                }
                self.audioRunning = true
            } catch {
                self.fail("the microphone couldn't start.", run: run)
                return
            }
            self.connect(key: key, run: run)
            self.work.append(Task {
                while !Task.isCancelled, run == self.run {
                    self.tick(run: run)
                    try? await Task.sleep(for: .milliseconds(33))
                }
            })
        })
    }

    func stop() {
        run += 1
        mock?.cancel()
        work.forEach { $0.cancel() }
        work = []
        gate.set(open: false)
        if started, let socket, engine?.isLive == true {
            socket.send(["type": "session.close"])
        }
        socket?.close()
        socket = nil
        route.set(nil, eventName: "")
        if audioRunning {
            audio.stop()
            audioRunning = false
        }
        started = false
        reading = false
        isPaused = false
        micLevel = 0
        retroLevel = 0
        if phase != .idle {
            phase = .ended
        }
    }

    private func fail(_ message: String, run failed: Int) {
        guard failed == run else { return }
        stop()
        notice = message
    }

    // MARK: Connecting, with fallback


    private func connect(key: String, run: Int) {
        guard attempt < Engine.order.count else {
            fail("couldn't start a voice session. \(skipped.last ?? "")", run: run)
            return
        }
        let engine = Engine.order[attempt]
        self.engine = engine
        started = false
        gate.set(open: false)
        socket?.close()
        let socket = DemoVoiceSocket()
        self.socket = socket
        let url: URL
        switch engine {
        case .live, .mock:
            route.set(socket, eventName: "session.input_audio.append")
            url = URL(string: "wss://api.openai.com/v1/live/sessions")!
        case let .realtime(model):
            route.set(socket, eventName: "input_audio_buffer.append")
            url = URL(string: "wss://api.openai.com/v1/realtime?model=\(model)")!
        }
        let (stream, continuation) = AsyncStream<Incoming>.makeStream()
        socket.connect(url: url, key: key) {
            continuation.yield(.open)
        } onMessage: { data in
            continuation.yield(.message(data))
        } onClose: { reason, status in
            continuation.yield(.closed(reason, status))
            continuation.finish()
        }
        let thisAttempt = attempt
        work.append(Task {
            for await incoming in stream {
                guard run == self.run, thisAttempt == self.attempt else { return }
                switch incoming {
                case .open: self.opened()
                case let .message(data): self.handle(data, key: key, run: run)
                case let .closed(reason, _):
                    if self.started {
                        self.fail(reason, run: run)
                    } else {
                        self.fallBack(reason, key: key, run: run)
                    }
                }
            }
        })
        // a connection that never starts is a failure too
        work.append(Task {
            try? await Task.sleep(for: .seconds(10))
            guard run == self.run, thisAttempt == self.attempt, !self.started else { return }
            self.fallBack("no answer in 10 s", key: key, run: run)
        })
    }

    private func fallBack(_ reason: String, key: String, run: Int) {
        guard run == self.run else { return }
        skipped.append("\(engine?.label ?? "?"): \(reason)")
        attempt += 1
        connect(key: key, run: run)
    }

    private func opened() {
        guard let engine else { return }
        switch engine {
        case let .live(model):
            socket?.send([
                "type": "session.start",
                "session": [
                    "model": model,
                    "instructions": brief.instructions,
                    "audio": ["format": ["type": "audio/pcm", "rate": 24000], "output": ["voice": "marin"]],
                    "delegation": ["type": "client"],
                    // S4 A: with no first words (a blank journal) Retro waits for him
                    "input": firstWords.isEmpty ? [] : [["type": "message", "role": "developer", "content": [["type": "input_text", "text": firstWords]]]],
                    "store": false,
                ] as [String: Any],
            ])
        case .realtime, .mock:
            break // waits for session.created
        }
    }

    private func began() {
        started = true
        gate.set(open: true)
        startedAt = Date()
        lastActivity = Date()
        phase = .listening
    }

    // MARK: Events

    private func handle(_ data: Data, key: String, run: Int) {
        guard let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let type = event["type"] as? String else { return }
        if type == "error" {
            let error = event["error"] as? [String: Any]
            let message = (error?["message"] as? String) ?? (error?["code"] as? String) ?? "openai reported an error."
            if !started {
                fallBack(String(message.prefix(140)), key: key, run: run)
            } else {
                notice = String(message.prefix(140))
            }
            return
        }
        switch engine {
        case .live: handleLive(type, event)
        case .realtime: handleRealtime(type, event)
        case .mock, nil: break
        }
    }

    private func handleLive(_ type: String, _ event: [String: Any]) {
        switch type {
        case "session.started":
            began()
        case "session.output_audio.delta":
            if let delta = event["delta"] as? String, let pcm = Data(base64Encoded: delta) {
                retroAudio(pcm)
            }
        case "session.output_transcript.delta":
            retroWords(event["delta"] as? String ?? "", itemID: nil)
        case "session.input_transcript.delta":
            heardWords(event["delta"] as? String ?? "", itemID: nil, final: false)
        case "session.delegation.created":
            if let delegation = event["delegation"] as? [String: Any], let id = delegation["id"] as? String {
                answerDelegation(id)
            }
        case "session.closed":
            let reason = event["reason"] as? String ?? "closed"
            notice = reason == "close_requested" ? nil : "the session ended (\(reason))."
            stop()
        default:
            break
        }
    }

    private func handleRealtime(_ type: String, _ event: [String: Any]) {
        switch type {
        case "session.created":
            socket?.send(["type": "session.update", "session": realtimeSession])
            began()
            // Retro speaks first, unless there is nothing to say first (S4 A: the blank journal waits for him)
            if !firstWords.isEmpty {
                socket?.send(["type": "response.create", "response": ["instructions": firstWords]])
            }
        case "response.output_item.added":
            if let item = event["item"] as? [String: Any], item["type"] as? String == "message" {
                retroItemID = item["id"] as? String
            }
        case "response.output_audio.delta", "response.audio.delta":
            if let delta = event["delta"] as? String, let pcm = Data(base64Encoded: delta) {
                retroAudio(pcm)
            }
        case "response.output_audio_transcript.delta", "response.audio_transcript.delta":
            retroWords(event["delta"] as? String ?? "", itemID: event["item_id"] as? String)
        case "input_audio_buffer.speech_started":
            phase = .hearing
            reading = false // flushed and truncated just below
            lastActivity = Date()
            if audio.isPlaying {
                let heard = audio.flush()
                if let item = retroItemID {
                    socket?.send(["type": "conversation.item.truncate", "item_id": item, "content_index": 0, "audio_end_ms": heard])
                }
            }
            if let id = event["item_id"] as? String {
                lines.append(Line(isRetro: false, text: "", itemID: id))
            }
        case "conversation.item.input_audio_transcription.delta":
            heardWords(event["delta"] as? String ?? "", itemID: event["item_id"] as? String, final: false)
        case "conversation.item.input_audio_transcription.completed":
            heardWords(event["transcript"] as? String ?? "", itemID: event["item_id"] as? String, final: true)
        default:
            break
        }
    }

    /// Retro's first turn: the article read word for word, or the session's opener.
    private var firstWords: String {
        guard let text = brief.readText else { return brief.opener }
        return "Start now by reading this aloud exactly as written, in a warm, unhurried voice, without any introduction, comment or question of your own. When you reach the end, stop and wait for him.\n<say>\n\(text)\n</say>"
    }

    private var realtimeSession: [String: Any] {
        let format: [String: Any] = ["type": "audio/pcm", "rate": 24000]
        return [
            "type": "realtime",
            "instructions": brief.instructions,
            "audio": [
                "input": [
                    "format": format,
                    "transcription": ["model": "gpt-4o-mini-transcribe"],
                    "turn_detection": ["type": "semantic_vad", "create_response": true, "interrupt_response": true],
                ] as [String: Any],
                "output": ["format": format, "voice": "marin"] as [String: Any],
            ] as [String: Any],
        ]
    }

    // MARK: What was said

    private func retroAudio(_ pcm: Data) {
        if !audio.isPlaying {
            audio.beginReply()
            heardSincePlayback = ""
        }
        audio.play(pcm)
        lastActivity = Date()
    }

    private func retroWords(_ delta: String, itemID: String?) {
        guard !delta.isEmpty else { return }
        let now = Date()
        lastActivity = now
        if reading {
            readHeard += delta
            return
        }
        if let last = lines.last, last.isRetro, itemID == nil || last.itemID == itemID, now.timeIntervalSince(lastRetroDelta) < 2.5 || itemID != nil {
            lines[lines.count - 1].text += delta
        } else {
            lines.append(Line(isRetro: true, text: delta.trimmingCharacters(in: .whitespaces), itemID: itemID))
        }
        lastRetroDelta = now
    }

    private func heardWords(_ text: String, itemID: String?, final: Bool) {
        let now = Date()
        lastActivity = now
        // he talks over the reading: the article stops where he came in, and it becomes a conversation
        if reading, text.split(separator: " ").count + heardSincePlayback.split(separator: " ").count >= 2 {
            endReading()
        }
        if let itemID {
            if let index = lines.lastIndex(where: { $0.itemID == itemID }) {
                lines[index].text = final ? text.trimmingCharacters(in: .whitespacesAndNewlines) : lines[index].text + text
            } else {
                lines.append(Line(isRetro: false, text: text, itemID: itemID))
            }
            lines.removeAll { !$0.isRetro && $0.itemID == itemID && final && $0.text.isEmpty }
        } else {
            guard !text.isEmpty else { return }
            if let last = lines.last, !last.isRetro, now.timeIntervalSince(lastHeardDelta) < 4 {
                lines[lines.count - 1].text += text
            } else {
                lines.append(Line(isRetro: false, text: text.trimmingCharacters(in: .whitespaces)))
            }
            lastHeardDelta = now
            phase = .hearing
            // GPT-Live yields on its own; audio already queued here is dropped once she is clearly talking over it
            if audio.isPlaying {
                heardSincePlayback += text
                if heardSincePlayback.split(separator: " ").count >= 3 {
                    audio.flush()
                    heardSincePlayback = ""
                }
            }
        }
    }

    /// The simplest answer to a delegation: everything Retro may know is already in its instructions.
    private func answerDelegation(_ id: String) {
        let answer = "Nothing more to look up: everything known about him is in your instructions. Answer from those, and if it is not there, say you don't have it yet and ask him."
        socket?.send(["type": "session.commentary.append", "delegation_id": id, "content": answer])
    }

    // MARK: Reading the article

    private func endReading() {
        guard reading else { return }
        reading = false
        if audio.isPlaying {
            audio.flush()
        }
    }

    /// The read-along: the share of the article heard so far, from the words received per second of audio.
    private func followReading() {
        guard reading, let text = brief.readText else { return }
        let (scheduled, played) = audio.totals
        if scheduled > 0.4, !readHeard.isEmpty {
            let perSecond = Double(readHeard.count) / scheduled
            readFraction = min(1, max(readFraction, played * perSecond / Double(max(text.count, 1))))
        }
        // the whole article has been said and heard: the page is his to answer
        // (or Retro went quiet for a while without finishing it)
        guard !readHeard.isEmpty, !audio.isPlaying else {
            readQuietSince = nil
            return
        }
        let since = readQuietSince ?? Date()
        readQuietSince = since
        let quiet = Date().timeIntervalSince(since)
        if (readHeard.count >= Int(Double(text.count) * 0.85) && quiet > 0.8) || quiet > 3 {
            readFraction = 1
            reading = false
        }
    }

    // MARK: Pause

    /// Holds Retro mid-word and stops sending the mic; nothing is lost.
    func pause() {
        guard isRunning, !isPaused else { return }
        isPaused = true
        gate.set(open: false)
        if mock == nil { audio.pause() }
    }

    func resume() {
        guard isRunning, isPaused else { return }
        isPaused = false
        gate.set(open: started)
        audio.resume()
        lastActivity = Date()
    }

    // MARK: The clock

    private func tick(run: Int) {
        micLevel = isPaused ? 0 : gate.level
        retroLevel = isPaused ? 0 : audio.outputLevel
        guard started else { return }
        followReading()
        if isPaused {
            lastActivity = Date()
            return
        }
        if audio.isPlaying {
            phase = .speaking
        } else if Date().timeIntervalSince(lastHeardDelta) < 1.2 || micLevel > 0.12 {
            phase = .hearing
        } else if phase != .connecting {
            phase = .listening
        }
        if micLevel > 0.12 || audio.isPlaying {
            lastActivity = Date()
        }
        let quiet = Date().timeIntervalSince(lastActivity)
        settled = quiet > Self.settleAfter
        quietEndsAt = quiet > Self.quietLimit - Self.quietWarning ? lastActivity.addingTimeInterval(Self.quietLimit) : nil
        if quiet > Self.quietLimit {
            endedQuiet = true
            quietEndsAt = nil
            fail("stopped after a quiet stretch, to save the session.", run: run)
            phase = .ended
        } else if let startedAt, Date().timeIntervalSince(startedAt) > Self.lengthLimit {
            fail("stopped at fifteen minutes.", run: run)
            phase = .ended
        }
    }
}
#endif
