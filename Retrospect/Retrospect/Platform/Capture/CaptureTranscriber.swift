//
//  CaptureTranscriber.swift
//  L-live (change 53): turns a finished recording into words on the phone (on-device speech only,
//  as the rest of the app does). Any failure gives nil and the note is kept with a plain line.
//
import Foundation
import Speech

extension Platform.Capture {
    enum Transcriber {
        static func transcribe(_ url: URL) async -> String? {
            // audit L3: on the phone or not at all, as the microphone's purpose string promises; a phone without
            // on-device recognition keeps the note with its plain line rather than send the sound to Apple's servers
            // picked as Platform.Speech.Recognizer does: Locale.current (en_FR, say) may not be a speech locale
            guard SFSpeechRecognizer.authorizationStatus() == .authorized,
                  let recognizer = (Locale.preferredLanguages + ["en-US"])
                      .compactMap({ SFSpeechRecognizer(locale: Locale(identifier: $0)) })
                      .first(where: { $0.supportsOnDeviceRecognition }),
                  recognizer.isAvailable else { return nil }
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.shouldReportPartialResults = false
            request.requiresOnDeviceRecognition = true
            // the processing limit cancels this task; that has to stop the recogniser and give nil at once,
            // or "processing" stays up (and every press is refused as busy) until the recogniser gives up
            let run = Run()
            return await withTaskCancellationHandler {
                await withCheckedContinuation { continuation in
                    run.wait(continuation)
                    run.hold(recognizer.recognitionTask(with: request) { result, error in
                        if let result, result.isFinal {
                            run.end(result.bestTranscription.formattedString)
                        } else if error != nil {
                            run.end(nil)
                        }
                    })
                }
            } onCancel: {
                run.cancel()
            }
        }

        /// One recognition: answers once (the words, or nil), and can be cancelled from any thread,
        /// before or after the recogniser's task exists.
        final class Run: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<String?, Never>?
            private var task: SFSpeechRecognitionTask?
            private var ended = false

            func wait(_ continuation: CheckedContinuation<String?, Never>) {
                lock.lock()
                let late = ended
                if !late {
                    self.continuation = continuation
                }
                lock.unlock()
                if late {
                    continuation.resume(returning: nil)
                }
            }

            func hold(_ task: SFSpeechRecognitionTask) {
                lock.lock()
                let late = ended
                if !late {
                    self.task = task
                }
                lock.unlock()
                if late {
                    task.cancel()
                }
            }

            func end(_ words: String?) {
                lock.lock()
                let waiting = continuation
                continuation = nil
                task = nil
                ended = true
                lock.unlock()
                waiting?.resume(returning: words)
            }

            func cancel() {
                lock.lock()
                let running = task
                lock.unlock()
                running?.cancel()
                end(nil)
            }
        }

        /// What a note says when no words came back: still kept, with its length.
        static func fallback(length: TimeInterval) -> String {
            "voice note · \(CaptureCopy.clock(length))"
        }
    }
}
