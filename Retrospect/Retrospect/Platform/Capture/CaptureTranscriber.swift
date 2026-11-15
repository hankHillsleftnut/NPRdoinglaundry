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
            guard SFSpeechRecognizer.authorizationStatus() == .authorized,
                  let recognizer = SFSpeechRecognizer(), recognizer.isAvailable else { return nil }
            let request = SFSpeechURLRecognitionRequest(url: url)
            request.shouldReportPartialResults = false
            if recognizer.supportsOnDeviceRecognition {
                request.requiresOnDeviceRecognition = true
            }
            return await withCheckedContinuation { continuation in
                var resumed = false
                recognizer.recognitionTask(with: request) { result, error in
                    guard !resumed else { return }
                    if let result, result.isFinal {
                        resumed = true
                        continuation.resume(returning: result.bestTranscription.formattedString)
                    } else if error != nil {
                        resumed = true
                        continuation.resume(returning: nil)
                    }
                }
            }
        }

        /// What a note says when no words came back: still kept, with its length.
        static func fallback(length: TimeInterval) -> String {
            "voice note · \(CaptureCopy.clock(length))"
        }
    }
}
