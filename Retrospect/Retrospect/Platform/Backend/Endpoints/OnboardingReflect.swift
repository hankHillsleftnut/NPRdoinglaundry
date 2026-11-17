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
        }

        struct Reflected: Decodable, Sendable, Equatable {
            let reflection: String
            let placeholder: Bool?
        }

        typealias Response = Reflected

        let content: Body

        init(question: String, answer: String) {
            content = Body(question: question, answer: answer)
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
