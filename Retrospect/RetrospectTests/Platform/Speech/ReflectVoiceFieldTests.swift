import Foundation
@testable import Retrospect
import Testing

/// Review PR #417 M2: a server from before F371 refuses the reflect door's `voice` field. The refusal is remembered
/// for the session, so every later reflection is asked (and counted against the door's limit) once, not twice.
@MainActor
struct ReflectVoiceFieldTests {
    typealias Door = Backend.Endpoints.OnboardingReflect

    @Test("the old server's refusal is asked again without the field once, then never with it")
    func refusalIsRemembered() async {
        let backend = ScriptedBackend()
        backend.script(Door.self, [
            .failure(Backend.Failure(.invalidRequest)),
            .success(.init(reflection: "london. noted.", placeholder: false)),
            .success(.init(reflection: "retrospect. noted.", placeholder: false)),
        ])
        let voice = Platform.Speech.ServerVoice(fetch: { _, _ in [] }, player: NoPlayer())
        let field = Platform.PersonStack.ReflectVoiceField()
        let first = await Platform.PersonStack.reflection("q1?", "london", client: backend, voice: voice, field: field)
        #expect(first == "london. noted.")
        #expect(field.isRefused)
        let second = await Platform.PersonStack.reflection("q2?", "retrospect", client: backend, voice: voice, field: field)
        #expect(second == "retrospect. noted.")
        #expect(backend.sent(Door.self).map(\.content.voice) == [true, nil, nil], "three asks for two reflections, not four")
    }

    @Test("a slow or failed reflect is not asked twice, and the new server's audio is held for the voice")
    func otherFailuresAreNotRetried() async {
        let backend = ScriptedBackend()
        backend.script(Door.self, [
            .failure(Backend.Failure(.timedOut)),
            .success(.init(reflection: "london. noted.", placeholder: false, audio: Data("mp3".utf8).base64EncodedString())),
        ])
        let player = NoPlayer()
        let voice = Platform.Speech.ServerVoice(fetch: { _, _ in [] }, player: player)
        let field = Platform.PersonStack.ReflectVoiceField()
        #expect(await Platform.PersonStack.reflection("q?", "a", client: backend, voice: voice, field: field) == nil)
        #expect(backend.sent(Door.self).count == 1)
        #expect(!field.isRefused)
        #expect(await Platform.PersonStack.reflection("q?", "london", client: backend, voice: voice, field: field) == "london. noted.")
        #expect(await voice.speak("london. noted.") == .heard)
        #expect(player.played == [Data("mp3".utf8)], "said from the audio that came with the words")
    }
}

@MainActor
private final class NoPlayer: Platform.Speech.ClipPlaying {
    private(set) var played: [Data] = []

    func play(_ clip: Data) async -> Bool {
        played.append(clip)
        return true
    }

    func stop() {}
}
