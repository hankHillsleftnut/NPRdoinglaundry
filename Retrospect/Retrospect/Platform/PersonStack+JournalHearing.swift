import Foundation

extension Platform.PersonStack {
    /// F576: the journal's ear, the phone's own recogniser. Closed with the stack, so the mic never outlives a sign-out.
    @MainActor
    final class JournalHearing: Group {
        let ear: LiveJournalEar

        private init(ear: LiveJournalEar) {
            self.ear = ear
        }

        static func open() -> JournalHearing {
            JournalHearing(ear: LiveJournalEar(recognizer: Platform.Speech.Recognizer()))
        }

        func close() async {
            ear.stop()
        }
    }

    var journalEar: LiveJournalEar {
        group(JournalHearing.self).ear
    }
}
