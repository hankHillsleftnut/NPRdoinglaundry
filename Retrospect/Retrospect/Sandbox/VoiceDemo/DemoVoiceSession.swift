//
//  DemoVoiceSession.swift
//  Retro Demo (DEBUG only): one live conversation with Retro.
//
//  Engine order: GPT-Live (gpt-live-1.1, then gpt-live-1) over its WebSocket with client delegation; if neither
//  starts, OpenAI Realtime (gpt-realtime-2.1, then gpt-realtime) with a `recall` tool. Both get the same
//  instructions and memory (RetroMemory). The phone connects to OpenAI directly with the key pasted into the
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

        var label: String {
            switch self {
            case let .live(model): model
            case let .realtime(model): "\(model) (fallback)"
            }
        }

        var isLive: Bool {
            if case .live = self { return true }
            return false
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
    }

    private enum Incoming { case open, message(Data), closed(String, Int?) }

    /// A forgotten session stops itself: both engines bill while open.
    static let quietLimit: TimeInterval = 150
    static let lengthLimit: TimeInterval = 15 * 60

    private(set) var phase: Phase = .idle
    private(set) var lines: [Line] = []
    /// Memories Retro has pulled or referred to, newest first.
    private(set) var memories: [MemoryFact] = []
    private(set) var engine: Engine?
    private(set) var notice: String?
    /// 0 to 1, for the orb.
    private(set) var micLevel: Float = 0
    private(set) var retroLevel: Float = 0
    private(set) var startedAt: Date?
    /// Engines that failed to start this time, with why (shown small, so the demo is honest about fallbacks).
    private(set) var skipped: [String] = []

    private let audio = DemoVoiceAudio()
    private let gate = DemoMicGate()
    private let route = DemoAudioRoute()
    private var socket: DemoVoiceSocket?
    private var work: [Task<Void, Never>] = []
    private var run = 0
    private var attempt = 0
    private var started = false
    private var audioRunning = false
    private var lastActivity = Date()
    private var lastHeardDelta = Date.distantPast
    private var lastRetroDelta = Date.distantPast
    private var retroItemID: String?
    private var heardSincePlayback = ""

    var isRunning: Bool { phase != .idle && phase != .ended }

    // MARK: Start and stop

    func start() {
        guard !isRunning else { return }
        guard let key = DemoKeyStore.key else {
            notice = "paste an openai key first."
            return
        }
        run += 1
        let run = run
        phase = .connecting
        notice = nil
        lines = []
        memories = []
        skipped = []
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
        case .live:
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
                    "instructions": RetroMemory.instructions(engine: "live"),
                    "audio": ["format": ["type": "audio/pcm", "rate": 24000], "output": ["voice": "marin"]],
                    "delegation": ["type": "client"],
                    "input": [["type": "message", "role": "developer", "content": [["type": "input_text", "text": RetroMemory.opener]]]],
                    "store": false,
                ] as [String: Any],
            ])
        case .realtime:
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
        case nil: break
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
            socket?.send(["type": "session.update", "session": Self.realtimeSession])
            began()
            // Retro speaks first
            socket?.send(["type": "response.create", "response": ["instructions": RetroMemory.opener]])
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
        case "response.function_call_arguments.done":
            guard let callID = event["call_id"] as? String else { return }
            let arguments = (event["arguments"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let query = (arguments?["query"] as? String) ?? lastHeard
            let found = RetroMemory.lookup(for: query)
            remember(found.facts)
            socket?.send(["type": "conversation.item.create", "item": ["type": "function_call_output", "call_id": callID, "output": found.content]])
            socket?.send(["type": "response.create"])
        default:
            break
        }
    }

    private static var realtimeSession: [String: Any] {
        let format: [String: Any] = ["type": "audio/pcm", "rate": 24000]
        return [
            "type": "realtime",
            "instructions": RetroMemory.instructions(engine: "realtime"),
            "audio": [
                "input": [
                    "format": format,
                    "transcription": ["model": "gpt-4o-mini-transcribe"],
                    "turn_detection": ["type": "semantic_vad", "create_response": true, "interrupt_response": true],
                ] as [String: Any],
                "output": ["format": format, "voice": "marin"] as [String: Any],
            ] as [String: Any],
            "tools": [[
                "type": "function",
                "name": "recall",
                "description": "Look up something specific from Maya's past (a person, a day, what she said, how often).",
                "parameters": [
                    "type": "object",
                    "properties": ["query": ["type": "string", "description": "What to look for, in a few words."]],
                    "required": ["query"],
                ] as [String: Any],
            ] as [String: Any]],
            "tool_choice": "auto",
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
        if let last = lines.last, last.isRetro, itemID == nil || last.itemID == itemID, now.timeIntervalSince(lastRetroDelta) < 2.5 || itemID != nil {
            lines[lines.count - 1].text += delta
        } else {
            lines.append(Line(isRetro: true, text: delta.trimmingCharacters(in: .whitespaces), itemID: itemID))
        }
        lastRetroDelta = now
        lastActivity = now
        if let last = lines.last {
            remember(RetroMemory.referenced(in: last.text))
        }
    }

    private func heardWords(_ text: String, itemID: String?, final: Bool) {
        let now = Date()
        lastActivity = now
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

    /// What she said most recently, for a lookup.
    private var lastHeard: String {
        lines.filter { !$0.isRetro }.suffix(2).map(\.text).joined(separator: " ")
    }

    private func answerDelegation(_ id: String) {
        let found = RetroMemory.lookup(for: lastHeard)
        remember(found.facts)
        socket?.send(["type": "session.commentary.append", "delegation_id": id, "content": found.content])
    }

    private func remember(_ facts: [MemoryFact]) {
        for fact in facts where !memories.contains(fact) {
            memories.insert(fact, at: 0)
        }
    }

    // MARK: The clock

    private func tick(run: Int) {
        micLevel = gate.level
        retroLevel = audio.outputLevel
        guard started else { return }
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
        if Date().timeIntervalSince(lastActivity) > Self.quietLimit {
            fail("stopped after a quiet stretch, to save the session.", run: run)
            phase = .ended
        } else if let startedAt, Date().timeIntervalSince(startedAt) > Self.lengthLimit {
            fail("stopped at fifteen minutes.", run: run)
            phase = .ended
        }
    }
}
#endif
