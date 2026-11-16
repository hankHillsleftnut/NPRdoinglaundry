//
//  LiveActivityTests.swift
//  L-live (changes 53, 54): the slip's words, the label stub's safe list, the suggested session
//  time, the content states ActivityKit encodes, and the capture's hand-over to the journal.
//
import AppIntents
import Foundation
@testable import Retrospect
import Testing

private let started = Date(timeIntervalSince1970: 1_800_000_000)

@Suite(.timeLimit(.minutes(1)))
struct CaptureCopyTests {
    private func state(_ phase: CaptureActivityAttributes.ContentState.Phase, label: String? = nil) -> CaptureActivityAttributes.ContentState {
        .init(phase: phase, startedAt: started, length: 42, label: label)
    }

    @Test("each capture state says what the founder asked for (F163)")
    func words() {
        #expect(CaptureCopy.lines(for: state(.recording)).title == "Taking this down.")
        #expect(CaptureCopy.lines(for: state(.processing)).title == "Retro recorded this thought.")
        #expect(CaptureCopy.lines(for: state(.processing)).detail == "it's being processed")
        #expect(CaptureCopy.lines(for: state(.filed, label: "work")).title == "Under work.")
        #expect(CaptureCopy.lines(for: state(.saved)).title == "Saved to your journal.")
        #expect(CaptureCopy.lines(for: state(.recording)).stubWord == "rec")
        #expect(CaptureCopy.lines(for: state(.filed, label: "work")).stubWord == nil, "the stub shows the stamp")
    }

    @Test("a filed card with no place still reads, and never shows what was said")
    func filedWithoutPlace() {
        #expect(CaptureCopy.lines(for: state(.filed, label: "  ")).title == "Under your journal.")
        #expect(CaptureCopy.islandWord(for: state(.filed, label: "health")) == "health")
        #expect(CaptureCopy.islandWord(for: state(.recording)) == nil, "the timer ticks there")
    }

    @Test("limits match the spec: 5 min cap, 60 s processing, 4 min linger, under Apple's 2 s per change")
    func limits() {
        #expect(CaptureCopy.recordingCap == 300)
        #expect(CaptureCopy.processingLimit == 60)
        #expect(CaptureCopy.linger == 240)
        #expect(RNumber.motionDurationSlow < 2)
    }

    @Test("clock reads minutes and seconds, rounding down")
    func clock() {
        #expect(CaptureCopy.clock(42.9) == "0:42")
        #expect(CaptureCopy.clock(245) == "4:05")
        #expect(CaptureCopy.clock(-3) == "0:00")
    }

    @Test("the tap opens the saved entry only with a real id")
    func link() {
        var filed = state(.filed, label: "work")
        #expect(CaptureCopy.link(for: filed) == nil)
        filed.entryID = "7B0D7A2E-0B0F-4A53-9D6E-3A1A4C3F2B10"
        #expect(CaptureCopy.link(for: filed)?.absoluteString == "retrospect://entry/7b0d7a2e-0b0f-4a53-9d6e-3a1a4c3f2b10")
    }
}

@Suite(.timeLimit(.minutes(1)))
struct SessionCopyTests {
    private let attributes = SessionActivityAttributes(episodeID: "6f1c2a52-6f0e-4d8b-9a55-0c1d2e3f4a5b", title: "The week you kept choosing the river", minutes: 12, window: "saturday session")

    @Test("a new session is a ticket: admit one, the minutes, the hook shown by default (F169)")
    func ready() {
        let lines = SessionCopy.lines(attributes, .init(phase: .ready, hook: "The river came up three times this week."))
        #expect(lines.kicker == "admit one · saturday session")
        #expect(lines.title == "The river came up three times this week.")
        #expect(lines.stubNumber == "12" && lines.stubWord == "min")
    }

    @Test("a hidden hook falls back to the plain line")
    func hiddenHook() {
        #expect(SessionCopy.lines(attributes, .init(phase: .ready, hook: nil)).title == "Your saturday session is ready.")
        #expect(SessionCopy.lines(attributes, .init(phase: .ready, hook: "  ")).title == "Your saturday session is ready.")
    }

    @Test("playing shows the part and the title; parts stay in range")
    func playing() {
        let lines = SessionCopy.lines(attributes, .init(phase: .playing, hook: nil, part: 2, parts: 4))
        #expect(lines.stubNumber == "2/4" && lines.stubWord == "part" && lines.kicker == nil)
        #expect(SessionCopy.lines(attributes, .init(phase: .playing, hook: nil, part: 9, parts: 4)).stubNumber == "4/4")
    }

    @Test("the tap is the episode link the router already reads")
    func link() throws {
        let url = try #require(SessionCopy.link(attributes))
        #expect(Routing.Parser.parse(url, inviteBase: nil) == .episode(id: attributes.episodeID))
        #expect(SessionCopy.compact(attributes) == "12m")
    }
}

@Suite(.timeLimit(.minutes(1)))
struct ActivityStateCodingTests {
    @Test("both content states survive ActivityKit's JSON round trip")
    func roundTrip() throws {
        let capture = CaptureActivityAttributes.ContentState(phase: .filed, startedAt: started, length: 42, label: "work", entryID: "x")
        let decodedCapture = try JSONDecoder().decode(CaptureActivityAttributes.ContentState.self, from: JSONEncoder().encode(capture))
        #expect(decodedCapture == capture)
        let session = SessionActivityAttributes.ContentState(phase: .playing, hook: "h", part: 2, parts: 4, partStartedAt: started, partEndsAt: started.addingTimeInterval(60))
        let decodedSession = try JSONDecoder().decode(SessionActivityAttributes.ContentState.self, from: JSONEncoder().encode(session))
        #expect(decodedSession == session)
    }
}

@Suite(.timeLimit(.minutes(1)))
struct CaptureLabelStubTests {
    @Test("only places from the safe list, from the person's own words")
    func places() {
        #expect(Platform.Capture.LabelStub.label(for: "The launch slipped again and the meeting ran long") == "work")
        #expect(Platform.Capture.LabelStub.label(for: "slept badly, then a long run") == "health")
        #expect(Platform.Capture.LabelStub.label(for: "Called mum about the weekend") == "family")
        #expect(Platform.Capture.LabelStub.label(for: "rent is due and the budget is tight") == "money")
    }

    @Test("unsure means no label: nothing matches, or two places tie")
    func unsure() {
        #expect(Platform.Capture.LabelStub.label(for: "the river was high today") == nil)
        #expect(Platform.Capture.LabelStub.label(for: "meeting about rent") == nil)
        #expect(Platform.Capture.LabelStub.label(for: "") == nil)
    }

    @Test("a label is never a person's name or anything said")
    func neverPrivate() {
        let allowed = Set(Platform.Capture.LabelStub.places.map(\.place))
        #expect(allowed == ["work", "health", "family", "money"])
        #expect(Platform.Capture.LabelStub.label(for: "Sam said the work thing is over") == "work")
    }
}

@Suite(.timeLimit(.minutes(1)))
struct SessionWindowTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/London") ?? .gmt
        return calendar
    }

    private func moment(weekday: Int, hour: Int, week: Int) -> Date {
        // 7 Nov 2026 is a Saturday (weekday 7)
        let saturday = calendar.date(from: DateComponents(year: 2026, month: 11, day: 7, hour: hour)) ?? started
        let offset = (weekday == 7 ? 0 : (weekday == 1 ? 1 : weekday - 7)) + week * 7
        return calendar.date(byAdding: .day, value: offset, to: saturday) ?? saturday
    }

    @Test("nothing noticed yet: Saturday at nine")
    func fallback() {
        #expect(Platform.Capture.SessionWindow.suggest(from: [], calendar: calendar) == .init(weekday: 7, hour: 9))
    }

    @Test("the weekend-morning hour used most becomes the suggestion (F169)")
    func learned() {
        let sundays = (0 ..< 4).map { moment(weekday: 1, hour: 10, week: $0) }
        let saturdays = (0 ..< 3).map { moment(weekday: 7, hour: 8, week: $0) }
        let weekdays = (0 ..< 9).map { moment(weekday: 3, hour: 9, week: $0) }
        let slot = Platform.Capture.SessionWindow.suggest(from: sundays + saturdays + weekdays, calendar: calendar)
        #expect(slot == .init(weekday: 1, hour: 10))
        #expect(Platform.Capture.SessionWindow.name(slot) == "sunday session")
    }

    @Test("a tie goes to Saturday, then the earlier hour; too few moments keep the default")
    func ties() {
        let both = (0 ..< 3).map { moment(weekday: 1, hour: 8, week: $0) } + (0 ..< 3).map { moment(weekday: 7, hour: 11, week: $0) }
        #expect(Platform.Capture.SessionWindow.suggest(from: both, calendar: calendar) == .init(weekday: 7, hour: 11))
        let few = (0 ..< 2).map { moment(weekday: 1, hour: 10, week: $0) }
        #expect(Platform.Capture.SessionWindow.suggest(from: few, calendar: calendar) == .init(weekday: 7, hour: 9))
    }
}

@Suite(.timeLimit(.minutes(1)), .serialized)
@MainActor
struct CaptureHandOverTests {
    private func controller() -> Platform.Capture.Controller {
        let defaults = UserDefaults(suiteName: "capture-tests-\(UUID().uuidString)") ?? .standard
        return Platform.Capture.Controller(defaults: defaults)
    }

    @Test("processing gives up at its limit and the note is still kept (spec §4: never leave processing up)")
    func processingLimit() async {
        let late = await Platform.Capture.Controller.withLimit(0.05) { () -> String? in
            try? await Task.sleep(for: .seconds(5))
            return "too late"
        }
        #expect(late == nil)
        let quick = await Platform.Capture.Controller.withLimit(5) { () -> String? in "words" }
        #expect(quick == "words")
    }

    @Test("a note waits on the phone until the journal takes it, then goes in order, once")
    func pendingFlush() async {
        let capture = controller()
        capture.pending = [
            .init(transcript: "one", recordingPath: "voice/a.m4a", durationSeconds: 3),
            .init(transcript: "two", recordingPath: "voice/b.m4a", durationSeconds: 4),
        ]
        await capture.flushPending()
        #expect(capture.pending.count == 2, "nobody to take it yet")

        var taken: [String] = []
        capture.deliver = { note in
            taken.append(note.transcript)
            return true
        }
        await capture.flushPending()
        #expect(taken == ["one", "two"])
        #expect(capture.pending.isEmpty)
        await capture.flushPending()
        #expect(taken == ["one", "two"], "never twice")
    }

    @Test("two flushes at once (launch and a finishing recording) hand each note exactly once")
    func concurrentFlush() async {
        let capture = controller()
        capture.pending = [
            .init(transcript: "one", recordingPath: "voice/a.m4a", durationSeconds: 3),
            .init(transcript: "two", recordingPath: "voice/b.m4a", durationSeconds: 4),
        ]
        var taken: [String] = []
        capture.deliver = { note in
            try? await Task.sleep(for: .milliseconds(20))
            taken.append(note.transcript)
            return true
        }
        async let launch: Void = capture.flushPending()
        async let recording: Void = capture.flushPending()
        // a note that finishes while the first flush is still handing over
        try? await Task.sleep(for: .milliseconds(5))
        capture.pending.append(.init(transcript: "three", recordingPath: "voice/c.m4a", durationSeconds: 5))
        async let third: Void = capture.flushPending()
        _ = await (launch, recording, third)
        #expect(taken == ["one", "two", "three"])
        #expect(capture.pending.isEmpty)
    }

    @Test("a note nobody took never says it is in the journal")
    func keptOnPhone() {
        typealias Controller = Platform.Capture.Controller
        #expect(Controller.ending(handed: false, label: nil) == .kept)
        #expect(Controller.ending(handed: false, label: "work") == .kept)
        #expect(Controller.ending(handed: true, label: nil) == .saved)
        #expect(Controller.ending(handed: true, label: "work") == .filed)
        let kept = CaptureCopy.lines(for: .init(phase: .kept, startedAt: Date(), length: 42))
        #expect(kept.title == "Saved on your phone.")
        #expect(kept.spoken == "Saved on your phone. Open Retrospect to check.")
        #expect(!kept.title.contains("journal") && !kept.detail.contains("journal"))
    }

    @Test("cancelling a recognition answers nil at once, and only once")
    func recognitionCancels() async {
        let run = Platform.Capture.Transcriber.Run()
        let words: String? = await withCheckedContinuation { continuation in
            run.wait(continuation)
            run.cancel()
            run.end("too late")
        }
        #expect(words == nil)
    }

    @Test("a refused hand-over keeps the note and the ones after it")
    func refused() async {
        let capture = controller()
        capture.pending = [.init(transcript: "one", recordingPath: "voice/a.m4a", durationSeconds: 3)]
        capture.deliver = { _ in false }
        await capture.flushPending()
        #expect(capture.pending.count == 1)
    }

    @Test("the recording's path is kept relative to documents, as Journal.VoiceNote expects")
    func relativePath() {
        let url = Platform.Capture.Controller.documents.appendingPathComponent("voice/x.m4a")
        #expect(Platform.Capture.Controller.relativePath(url) == "voice/x.m4a")
    }

    @Test("the attempt log keeps the last 40 and holds no words")
    func attemptLog() {
        let defaults = UserDefaults(suiteName: "capture-log-\(UUID().uuidString)") ?? .standard
        for index in 0 ..< 45 {
            Platform.Capture.AttemptLog.append(.init(at: started, route: "background", locked: index.isMultiple(of: 2), outcome: .recording, detail: nil), to: defaults)
        }
        #expect(Platform.Capture.AttemptLog.read(from: defaults).count == 40)
        let line = Platform.Capture.AttemptLog.line(.init(at: started, route: "app", locked: true, outcome: .refusedMic, detail: "busy"))
        #expect(line.hasSuffix("app locked → refusedMic (busy)"))
    }

    @Test("push-to-start is off by default and its body carries no private words")
    func pushToStart() {
        #expect(Platform.Capture.PushToStart.isOn == false)
        let body = Platform.Capture.PushToStart.registration(token: Data([0xAB, 0x01]), environment: "sandbox", appVersion: "1.0")
        #expect(body.token == "ab01" && body.kind == "liveActivityStart" && body.activity == "SessionActivityAttributes")
    }
}

@Suite(.timeLimit(.minutes(1)), .serialized)
@MainActor
struct CaptureIntentTests {
    @Test("the Control's intent starts the capture on its own route (F271), without opening the app first")
    func controlRoute() async throws {
        var routes: [CaptureRoute] = []
        let saved = CaptureBridge.begin
        defer { CaptureBridge.begin = saved }
        CaptureBridge.begin = { routes.append($0) }
        _ = try await ControlCaptureIntent().perform()
        _ = try await StartCaptureIntent().perform()
        #expect(routes == [.control, .background])
        #expect(ControlCaptureIntent.openAppWhenRun == false)
        if #available(iOS 26.0, *) {
            #expect(ControlCaptureIntent.supportedModes.contains(.background))
            #expect(StartCaptureIntent.supportedModes.contains(.background))
        }
    }

    @Test("the fallback route opens the app; nothing records where no recorder is connected")
    func fallbackAndNoRecorder() async {
        #expect(OpenCaptureIntent.openAppWhenRun)
        let saved = CaptureBridge.begin
        defer { CaptureBridge.begin = saved }
        CaptureBridge.begin = nil
        await #expect(throws: CaptureStartError.noRecorder) { try await CaptureBridge.start(.control) }
    }

    @Test("F272: A records without the app; only if A fails does B bring the app forward; C only if both fail")
    func fallbackChain() async throws {
        let savedBegin = CaptureBridge.begin
        defer {
            CaptureBridge.begin = savedBegin
            UserDefaults.standard.removeObject(forKey: CaptureRouteChoice.key)
        }
        UserDefaults.standard.removeObject(forKey: CaptureRouteChoice.key)
        var tried: [CaptureRoute] = []
        var foregrounded = 0

        // A works: the app never comes forward
        CaptureBridge.begin = { tried.append($0) }
        try await CaptureBridge.pressed(.background) { foregrounded += 1 }
        #expect(tried == [.background] && foregrounded == 0)

        // A refused: B in the foreground
        tried = []
        CaptureBridge.begin = { route in
            tried.append(route)
            if route == .background { throw CaptureStartError.micUnavailable("locked") }
        }
        try await CaptureBridge.pressed(.background) { foregrounded += 1 }
        #expect(tried == [.background, .dynamicForeground] && foregrounded == 1)

        // A and B refused: C, with both reasons kept for the log
        tried = []
        CaptureBridge.begin = { route in
            tried.append(route)
            if route != .app { throw CaptureStartError.micUnavailable("\(route)") }
        }
        try await CaptureBridge.pressed(.control) { foregrounded += 1 }
        #expect(tried == [.control, .dynamicForeground, .app])
        #expect(CaptureBridge.fallbackReason?.contains("A:") == true && CaptureBridge.fallbackReason?.contains("B:") == true)
        CaptureBridge.fallbackReason = nil
    }

    @Test("the LA0 switch: forcing A never opens the app; forcing C goes straight to the app")
    func forcedRoutes() async {
        let savedBegin = CaptureBridge.begin
        defer {
            CaptureBridge.begin = savedBegin
            UserDefaults.standard.removeObject(forKey: CaptureRouteChoice.key)
        }
        var tried: [CaptureRoute] = []
        var foregrounded = 0
        var forced = CaptureRouteChoice.a
        let savedRead = CaptureRouteChoice.read
        defer { CaptureRouteChoice.read = savedRead }
        CaptureRouteChoice.read = { forced }
        CaptureBridge.begin = { route in
            tried.append(route)
            if route == .background { throw CaptureStartError.micUnavailable("locked") }
        }
        await #expect(throws: CaptureStartError.self) { try await CaptureBridge.pressed(.background) { foregrounded += 1 } }
        #expect(tried == [.background] && foregrounded == 0)

        tried = []
        forced = .c
        try? await CaptureBridge.pressed(.background) { foregrounded += 1 }
        #expect(tried == [.app] && foregrounded == 1)
    }
}

/// 16 Nov crash (iOS 27.3, Action button with the app not open): "AudioRecordingIntent was performed with
/// an active audio session but without a Live Activity" ends the app.
@Suite(.timeLimit(.minutes(1)), .serialized)
@MainActor
struct CaptureNeedsSlipTests {
    private struct Refused: Error {}

    @Test("the recording intents may start a Live Activity while the app is not on screen")
    func intentsMayStartActivities() {
        #expect(StartCaptureIntent() is any LiveActivityIntent)
        #expect(StartCaptureDynamicIntent() is any LiveActivityIntent)
        #expect(ControlCaptureIntent() is any LiveActivityIntent)
    }

    @Test(
        "when the Live Activity can't start, an intent's press leaves the mic off and says why",
        arguments: [CaptureRoute.background, .control, .dynamic, .dynamicForeground, .app]
    )
    func noSlipNoMic(route: CaptureRoute) async {
        let defaults = UserDefaults(suiteName: "capture-tests-\(UUID().uuidString)") ?? .standard
        let capture = Platform.Capture.Controller(defaults: defaults)
        capture.recordPermission = { .granted }
        capture.requestActivity = { _, _ in throw Refused() }
        var refused = false
        do {
            try await capture.begin(route)
        } catch CaptureStartError.noLiveActivity {
            refused = true
        } catch {}
        #expect(refused, "the press must stop before the audio session")
        #expect(capture.phase == .idle && capture.lastState == nil)
        #expect(Platform.Capture.AttemptLog.read(from: defaults).last?.outcome == .noLiveActivity)
    }

    @Test("no slip anywhere: the press moves to the app, and the app records after the intent has returned")
    func noSlipFallsBackWithoutThrowing() async throws {
        let savedBegin = CaptureBridge.begin
        let savedAfter = CaptureBridge.beginAfterIntent
        let savedRead = CaptureRouteChoice.read
        defer {
            CaptureBridge.begin = savedBegin
            CaptureBridge.beginAfterIntent = savedAfter
            CaptureRouteChoice.read = savedRead
            CaptureBridge.fallbackReason = nil
        }
        CaptureRouteChoice.read = { .auto }
        var tried: [CaptureRoute] = []
        var later: [CaptureRoute] = []
        var foregrounded = 0
        CaptureBridge.begin = { route in
            tried.append(route)
            throw CaptureStartError.noLiveActivity("Target is not foreground")
        }
        CaptureBridge.beginAfterIntent = { later.append($0) }
        try await CaptureBridge.pressed(.background) { foregrounded += 1 }
        #expect(tried == [.background, .dynamicForeground, .app] && foregrounded == 1 && later == [.app])

        // the slip starts once the app is in front: B records there, nothing is left for later
        tried = []
        later = []
        CaptureBridge.begin = { route in
            tried.append(route)
            if route == .background {
                throw CaptureStartError.noLiveActivity("Target is not foreground")
            }
        }
        try await CaptureBridge.pressed(.background) { foregrounded += 1 }
        #expect(tried == [.background, .dynamicForeground] && foregrounded == 2 && later.isEmpty)
    }
}

@Suite(.timeLimit(.minutes(1)))
struct LiveActivityComplianceTests {
    private let attributes = SessionActivityAttributes(
        episodeID: "6f1c2a52-6f0e-4d8b-9a55-0c1d2e3f4a5b", title: "The week", minutes: 12, window: "saturday session"
    )

    @Test("F280: capture outranks the session ticket, so a recording always takes the island")
    func relevance() {
        #expect(CaptureCopy.relevance == 100)
        #expect(SessionCopy.relevance == 50)
        #expect(CaptureCopy.relevance > SessionCopy.relevance)
    }

    @Test("F280: past its stale date a card stops promising (recording and processing say it's kept)")
    func staleCapture() {
        let recording = CaptureActivityAttributes.ContentState(phase: .recording, startedAt: started)
        #expect(CaptureCopy.lines(for: recording, stale: true).title == "Saved on your phone.")
        #expect(CaptureCopy.lines(for: recording, stale: false).title == "Taking this down.")
        let filed = CaptureActivityAttributes.ContentState(phase: .filed, startedAt: started, label: "work")
        #expect(CaptureCopy.lines(for: filed, stale: true).title == "Under work.", "a finished card is still true when stale")
    }

    @Test("F280: a ticket whose window is over says so, and ends 15 minutes after the window")
    func staleSession() {
        #expect(SessionCopy.lines(attributes, .init(phase: .ready, hook: "h"), stale: true).title == "Still in Podcasts.")
        #expect(SessionCopy.lines(attributes, .init(phase: .playing, hook: "h", part: 1, parts: 2), stale: true).stubWord == "part")
        #expect(SessionCopy.afterWindow == 15 * 60)
        #expect(Platform.Capture.SessionTickets.window == 60 * 60)
        #expect(attributes.windowEndsAt == nil)
    }

    @Test("F280: the lock card is at least 84 tall with 14 margins, and the control sits concentric (20/20/20)")
    func lockGeometry() {
        #expect(SlipMetrics.lockMinHeight == 84)
        #expect(SlipMetrics.margin == 14)
        #expect(SlipMetrics.controlInset * 2 + SlipMetrics.control == SlipMetrics.lockMinHeight)
        #expect(SlipMetrics.compactMaxWidth <= 52.33 && SlipMetrics.minimalMaxWidth <= 45)
    }
}
