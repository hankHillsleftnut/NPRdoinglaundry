import Foundation

extension Backend.Endpoints {
    /// `POST /v2/onboarding/reflect` (WK.onboarding-voice, F340, contract 01): the short line Retro says back after a
    /// spoken answer, written for that answer by a small model on the server and checked by its rules
    /// (`placeholder: false`), or one of its neutral lines (`placeholder: true`). Stores nothing. The app waits
    /// `VoiceTiming.reflectTimeout` and never retries: a late line is worse than its own "got it. thank you.".
    struct OnboardingReflect: Backend.Endpoint {
        struct Body: Codable, Sendable, Equatable {
            /// The question as the app asked it (the app owns the copy).
            let question: String
            /// The person's words.
            let answer: String
            /// F371: also answer with the line's audio in Retro's voice (one round trip for the words and the voice).
            /// Nil is left out of the body (a server from before F371 refuses the field).
            let voice: Bool?
        }

        struct Reflected: Decodable, Sendable, Equatable {
            let reflection: String
            let placeholder: Bool?
            /// Base64 MP3 of the line when `voice` was asked and the server could voice it.
            let audio: String?

            init(reflection: String, placeholder: Bool?, audio: String? = nil) {
                self.reflection = reflection
                self.placeholder = placeholder
                self.audio = audio
            }

            var clip: Data? {
                audio.flatMap { Data(base64Encoded: $0) }.flatMap { $0.isEmpty ? nil : $0 }
            }
        }

        typealias Response = Reflected

        let content: Body

        init(question: String, answer: String, voice: Bool = false) {
            content = Body(question: question, answer: answer, voice: voice ? true : nil)
        }

        var method: Backend.Method {
            .post
        }

        var path: Backend.PathTemplate {
            .onboardingReflect
        }

        var body: Body? {
            content
        }

        var timeout: Duration {
            VoiceTiming.reflectTimeout
        }

        var retry: Backend.RetryPolicy {
            .never
        }
    }
}
