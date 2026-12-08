//
//  DemoVoiceAudio.swift
//  Retro Demo (from the F376 Voice Lab, DEBUG only): one audio engine for both modes. The mic comes out as PCM16 mono at
//  24 kHz (what the OpenAI Realtime socket takes); replies go in as the same format and play at once. Voice
//  processing is on, so the phone cancels Retro's own voice out of the mic and the person can talk over it.
//
#if DEBUG
import AVFoundation

final class DemoVoiceAudio: @unchecked Sendable {
    static let rate: Double = 24_000

    /// One piece of mic audio (PCM16 mono 24 kHz) and how loud it was, 0 to 1. Called on the audio thread.
    typealias MicHandler = @Sendable (_ pcm: Data, _ level: Float) -> Void

    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let playFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: DemoVoiceAudio.rate, channels: 1, interleaved: false)
    private let micFormat = AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: DemoVoiceAudio.rate, channels: 1, interleaved: true)
    private let lock = NSLock()
    private var converter: AVAudioConverter?
    private var attached = false
    /// Counts flushes, so a buffer cut off mid-play is not counted as heard.
    private var generation = 0
    private var scheduledFrames = 0
    private var playedFrames = 0
    /// Since start, never reset by a flush: what the page's read-along follows.
    private var allScheduled = 0
    private var allPlayed = 0

    enum Failure: Error { case noFormat, noInput }

    /// True when the phone's echo cancellation could not be turned on (the simulator): Retro may hear itself.
    private(set) var echoCancellationFailed = false

    func start(onMic: @escaping MicHandler) throws {
        guard let playFormat else { throw Failure.noFormat }
        lock.lock()
        allScheduled = 0
        allPlayed = 0
        lock.unlock()
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playAndRecord, mode: .voiceChat, options: [.defaultToSpeaker])
        try? session.setPreferredIOBufferDuration(0.01)
        try session.setActive(true)

        let input = engine.inputNode
        do {
            try input.setVoiceProcessingEnabled(true)
        } catch {
            echoCancellationFailed = true
        }
        if !attached {
            engine.attach(player)
            attached = true
        }
        engine.connect(player, to: engine.mainMixerNode, format: playFormat)
        guard input.outputFormat(forBus: 0).sampleRate > 0 else { throw Failure.noInput }
        input.removeTap(onBus: 0)
        input.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self, let (pcm, level) = self.converted(buffer) else { return }
            onMic(pcm, level)
        }
        engine.mainMixerNode.removeTap(onBus: 0)
        engine.mainMixerNode.installTap(onBus: 0, bufferSize: 1024, format: nil) { [weak self] buffer, _ in
            guard let self, let data = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
            var sum: Float = 0
            for index in 0 ..< Int(buffer.frameLength) { sum += data[index] * data[index] }
            let level = min(1, (sum / Float(buffer.frameLength)).squareRoot() * 5)
            self.lock.lock(); self.outLevel = level; self.lock.unlock()
        }
        engine.prepare()
        try engine.start()
        player.play()
    }

    /// How loud Retro is right now, 0 to 1 (metered at the mixer, so it follows what is heard).
    var outputLevel: Float {
        lock.lock()
        defer { lock.unlock() }
        return outLevel
    }

    private var outLevel: Float = 0

    func stop() {
        engine.inputNode.removeTap(onBus: 0)
        engine.mainMixerNode.removeTap(onBus: 0)
        _ = flush()
        player.stop()
        engine.stop()
        converter = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: [.notifyOthersOnDeactivation])
    }

    /// Queues reply audio (PCM16 mono 24 kHz, little-endian); it starts as soon as the queue reaches it.
    func play(_ pcm: Data) {
        let frames = pcm.count / 2
        guard frames > 0, engine.isRunning, let playFormat,
              let buffer = AVAudioPCMBuffer(pcmFormat: playFormat, frameCapacity: AVAudioFrameCount(frames)),
              let samples = buffer.floatChannelData?[0]
        else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            for index in 0 ..< frames {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: index * 2, as: Int16.self))
                samples[index] = Float(sample) / 32_768
            }
        }
        lock.lock()
        scheduledFrames += frames
        allScheduled += frames
        let current = generation
        lock.unlock()
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.played(frames, generation: current)
        }
        if !player.isPlaying {
            player.play()
        }
    }

    /// Stops what is playing and drops what is queued. Returns how many milliseconds of this reply were heard.
    @discardableResult
    func flush() -> Int {
        lock.lock()
        generation += 1
        let heard = Int(Double(playedFrames) / Self.rate * 1000)
        allScheduled -= max(0, scheduledFrames - playedFrames)
        scheduledFrames = 0
        playedFrames = 0
        lock.unlock()
        // outside the lock: stopping calls the completion handlers of everything still queued
        player.stop()
        if engine.isRunning {
            player.play()
        }
        return heard
    }

    /// A new reply starts: its heard time counts from zero.
    func beginReply() {
        lock.lock()
        if scheduledFrames <= playedFrames {
            scheduledFrames = 0
            playedFrames = 0
        }
        lock.unlock()
    }

    /// Seconds of Retro's audio scheduled and heard since start (flushed audio is never heard).
    var totals: (scheduled: Double, played: Double) {
        lock.lock()
        defer { lock.unlock() }
        return (Double(allScheduled) / Self.rate, Double(allPlayed) / Self.rate)
    }

    /// Holds what is playing where it is; `resume` carries on from there.
    func pause() {
        player.pause()
    }

    func resume() {
        if engine.isRunning {
            player.play()
        }
    }

    /// Reply audio is still queued or playing.
    var isPlaying: Bool {
        lock.lock()
        defer { lock.unlock() }
        return scheduledFrames > playedFrames
    }

    private func played(_ frames: Int, generation played: Int) {
        lock.lock()
        if played == generation {
            playedFrames += frames
            allPlayed += frames
        }
        lock.unlock()
    }

    /// The mic's buffer as PCM16 mono 24 kHz, and its level. The converter is rebuilt if the mic's format changes.
    private func converted(_ buffer: AVAudioPCMBuffer) -> (Data, Float)? {
        guard let micFormat, buffer.frameLength > 0 else { return nil }
        if converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: micFormat)
        }
        guard let converter else { return nil }
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * Self.rate / buffer.format.sampleRate) + 32
        guard let out = AVAudioPCMBuffer(pcmFormat: micFormat, frameCapacity: capacity) else { return nil }
        var fed = false
        var failure: NSError?
        converter.convert(to: out, error: &failure) { _, status in
            if fed {
                status.pointee = .noDataNow
                return nil
            }
            fed = true
            status.pointee = .haveData
            return buffer
        }
        let frames = Int(out.frameLength)
        guard failure == nil, frames > 0, let samples = out.int16ChannelData?[0] else { return nil }
        var sum: Float = 0
        for index in 0 ..< frames {
            let value = Float(samples[index]) / 32_768
            sum += value * value
        }
        let level = min(1, (sum / Float(frames)).squareRoot() * 4)
        return (Data(bytes: samples, count: frames * 2), level)
    }
}
#endif
