import Foundation

extension Backend.Endpoints {
    /// `GET /v2/onboarding/dreaming` (change 48, F243 E1, F260): getting ready's thinking-aloud lines, from the brain's
    /// first read of the person's calendar and mail as it happens. Every line has passed the change 52 teaser checks
    /// (no one else's name, nothing private, nothing the read doesn't say) on the brain and the door's shape check.
    /// The page asks every 10 s with its episode watch; a late or failed answer just leaves the lines as they were.
    struct OnboardingDreaming: Backend.Endpoint {
        struct Line: Decodable, Sendable, Equatable {
            let id: String
            let text: String
        }

        struct Dreaming: Decodable, Sendable, Equatable {
            let lines: [Line]
            /// "calendar" and/or "mail": what the read has stored anything from. Unknown values are kept as they come.
            let sources: [String]
            /// The read is still going.
            let reading: Bool
        }

        typealias Response = Dreaming

        var method: Backend.Method {
            .get
        }

        var path: Backend.PathTemplate {
            .onboardingDreaming
        }

        var timeout: Duration {
            .seconds(6)
        }
    }
}
