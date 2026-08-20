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
    /// One recognised piece of speech with the moment it was said — the timings
    /// are what let a speaker be attached to it later.
    struct Token: Sendable {
        let text: String
        let start: Double
        let end: Double
    }

    @MainActor
    static func transcribe(fileAt url: URL) async throws -> String {
        tokensToText(try await timedTokens(fileAt: url))
    }

    /// Flatten tokens back to plain text.
    static func tokensToText(_ tokens: [Token]) -> String {
        tokens.map(\.text).joined().trimmingCharacters(in: .whitespacesAndNewlines)
    }

    @MainActor
    static func timedTokens(fileAt url: URL) async throws -> [Token] {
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

        let finalText = try await collector.value

        // Break the finalized AttributedString into timed tokens. Each run carries
        // its own audioTimeRange, which is what makes speaker attribution possible.
        var tokens: [Token] = []
        for run in finalText.runs {
            let piece = String(finalText[run.range].characters)
            guard let range = run.audioTimeRange else { continue }
            let start = range.start.seconds
            let end = range.end.seconds
            guard start.isFinite, end.isFinite else { continue }
            tokens.append(Token(text: piece, start: start, end: end))
        }
        return tokens
    }

    /// Lay a transcript out by speaker, using the diarizer's spans.
    ///
    /// Labels are "Speaker 1", "Speaker 2" … in order of first appearance, and they
    /// are DELIBERATELY generic: the app is guessing, and a guess should not put a
    /// name on someone. Michael renames them afterwards, which is the whole reason
    /// an over-split is an annoyance rather than a failure.
    static func layOut(tokens: [Token], spans: [SpeakerSpan], names: [String: String]) -> String {
        layOutDetectingSpeakers(tokens: tokens, spans: spans, names: names).text
    }

    /// The same layout, also reporting which generic labels it used, so a rename
    /// screen can list them without re-running the diarizer.
    static func layOutDetectingSpeakers(tokens: [Token],
                                        spans: [SpeakerSpan],
                                        names: [String: String]) -> (text: String, speakers: [String]) {
        guard !tokens.isEmpty else { return ("", []) }
        var labelFor: [String: String] = [:]
        var next = 1
        func label(_ id: String) -> String {
            if let existing = labelFor[id] { return existing }
            let generic = "Speaker \(next)"
            next += 1
            labelFor[id] = generic
            return generic
        }
        func speaker(at t: Double) -> String? {
            spans.first { t >= $0.start && t <= $0.end }?.speaker
        }

        var lines: [String] = []
        var current: String?
        var buffer = ""
        // Tracks the last speaker the diarizer actually had an opinion about.
        var lastKnown = "Speaker 1"
        for token in tokens {
            let mid = (token.start + token.end) / 2
            // A gap in the spans means the diarizer had NO OPINION about this
            // moment — not that a different person spoke. It used to emit
            // "Speaker ?", which leaked a placeholder into Michael's transcript
            // AND could not be renamed, because it was never a real detected
            // speaker. Carrying the previous speaker forward is both truer to what
            // the diarizer said and readable.
            let raw: String
            if spans.isEmpty {
                raw = "Speaker 1"
            } else if let found = speaker(at: mid).map(label) {
                raw = found
                lastKnown = found
            } else {
                raw = lastKnown
            }
            let shown = names[raw] ?? raw
            if shown != current {
                if let c = current, !buffer.trimmingCharacters(in: .whitespaces).isEmpty {
                    lines.append("\(c): \(buffer.trimmingCharacters(in: .whitespaces))")
                }
                current = shown
                buffer = token.text
            } else {
                buffer += token.text
            }
        }
        if let c = current, !buffer.trimmingCharacters(in: .whitespaces).isEmpty {
            lines.append("\(c): \(buffer.trimmingCharacters(in: .whitespaces))")
        }
        // In order of first appearance, which is the order they read in.
        let used = labelFor.values.sorted { a, b in
            (Int(a.dropFirst(8)) ?? 0) < (Int(b.dropFirst(8)) ?? 0)
        }
        return (lines.joined(separator: "\n\n"), used.isEmpty ? ["Speaker 1"] : used)
    }
}
#endif
