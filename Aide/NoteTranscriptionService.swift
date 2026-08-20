//
//  NoteTranscriptionService.swift
//  Lighthouse
//
//  On-device transcription for a recording made into a note.
//
//  WHY SpeechAnalyzer AND NOT SFSpeechRecognizer. Michael recorded his doctor's
//  visit with Transcription Keeper on 17 August and it never transcribed. Reading
//  that app's code found two defects: `requiresOnDeviceRecognition` was never set,
//  so it defaulted to false and the audio went to Apple's SERVERS, where
//  SFSpeechRecognizer caps at roughly a minute — against a 19½-minute recording.
//  And its async wrapper only resumed on an error or `isFinal`, so when neither
//  arrived it hung forever, presenting as "it just never transcribed."
//
//  SpeechAnalyzer (OS 26+) fixes both by construction: on-device, no length cap,
//  and it finishes. The call sequence below is not recalled — it is lifted from a
//  spike run against Michael's actual 19½-minute file on 2026-08-19, which
//  produced 2,296 timed tokens.
//
//  THE RULE THIS SERVICE OBEYS: the recording is irreplaceable, the transcript is
//  regenerable. So this is always called AFTER the audio is safely stored, never
//  as a condition of storing it, and it can be re-run later against the saved
//  file. A failure here degrades to "you have the audio, transcript pending" —
//  never to nothing.
//

#if os(iOS)
import Foundation
import AVFoundation
import Speech

enum NoteTranscriptionService {
    enum Failure: LocalizedError {
        case unsupportedLocale
        case modelUnavailable(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedLocale:
                return "This device does not have an on-device speech model for English."
            case .modelUnavailable(let why):
                return "The on-device speech model could not be prepared: \(why)"
            }
        }
    }

    /// Transcribe a saved audio file entirely on this device.
    ///
    /// Returns plain text. Timed tokens are available from the same runs if a
    /// later feature needs them (speaker labelling is NOT done here — Apple does
    /// no diarization, and the FluidAudio package that does is a separate
    /// dependency Michael has not added to this project).
    @MainActor
    static func transcribe(fileAt url: URL) async throws -> String {
        let locale = Locale(identifier: "en-US")
        let transcriber = SpeechTranscriber(locale: locale,
                                            transcriptionOptions: [],
                                            reportingOptions: [],
                                            attributeOptions: [.audioTimeRange])

        let supported = await SpeechTranscriber.supportedLocales
        guard supported.contains(where: { $0.identifier(.bcp47) == "en-US" }) else {
            throw Failure.unsupportedLocale
        }

        // Make sure the on-device model is present and the locale reserved.
        do {
            if let request = try await AssetInventory.assetInstallationRequest(supporting: [transcriber]) {
                try await request.downloadAndInstall()
            }
            let reserved = await AssetInventory.reservedLocales
            if !reserved.contains(where: { $0.identifier(.bcp47) == locale.identifier(.bcp47) }) {
                try await AssetInventory.reserve(locale: locale)
            }
        } catch {
            throw Failure.modelUnavailable(error.localizedDescription)
        }

        let file = try AVAudioFile(forReading: url)
        let analyzer = SpeechAnalyzer(modules: [transcriber])

        var finalized = AttributedString()
        let collector = Task { @MainActor in
            for try await result in transcriber.results {
                finalized += result.text
            }
            return finalized
        }

        _ = try await analyzer.analyzeSequence(from: file)
        try await analyzer.finalizeAndFinishThroughEndOfInput()

        let text = try await collector.value
        return String(text.characters).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
#endif
