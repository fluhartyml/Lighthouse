//
//  NoteDiarizationService.swift
//  Lighthouse
//
//  WHO said it, not just what was said.
//
//  Michael asked for this on 17 August — doctor versus patient — and it is half of
//  what he actually wanted from a recorded visit. Apple does NOT do speaker
//  diarization: SpeechAnalyzer returns words and timings and never a speaker. So
//  this uses FluidAudio, an on-device Swift package, which means the audio still
//  never leaves the device.
//
//  WHY IT NEARLY DID NOT GET BUILT, recorded because the reasoning was wrong. The
//  spike on 2026-08-19 worked on his real 19½-minute file but OVER-SPLIT his doctor
//  into a third voice, and I treated that as a reason to leave the feature out.
//  He corrected it: "the third person split was an annoyance that could have easily
//  been corrected by the user, not a disqualifier for at least trying."
//
//  He is right, and it changes the design rather than just the decision: THE
//  SPEAKER LABELS ARE A SUGGESTION THE USER CORRECTS, NOT A CLAIM THE APP HAS TO
//  GET RIGHT. Once relabelling is two taps, imperfect clustering is an annoyance
//  instead of a failure — the same shape as everything else he has locked, where
//  the app proposes and he decides.
//
//  The call sequence below is lifted from that spike, not recalled.
//

import Foundation

/// One stretch of audio attributed to one speaker.
///
/// Defined OUTSIDE the FluidAudio guard on purpose: the transcript layout that
/// consumes these must compile whether or not the package is present, so the app
/// still builds and runs (with a single unattributed speaker) before the
/// dependency is added.
struct SpeakerSpan: Sendable {
    let speaker: String
    let start: Double
    let end: Double
}

#if os(iOS)
#if canImport(FluidAudio)
import Foundation
import AVFoundation
import FluidAudio

enum NoteDiarizationService {
    /// How many voices to expect. Two is the right default for the case this was
    /// built for — a conversation between two people — and it is exactly the knob
    /// that stops the over-split. Exposed rather than buried, because the user is
    /// the one who knows how many people were in the room.
    static func diarize(fileAt url: URL, expectedSpeakers: Int = 2) async throws -> [SpeakerSpan] {
        let samples = try readMono16k(url: url)
        var config = DiarizerConfig()
        config.numClusters = max(1, expectedSpeakers)
        let diarizer = DiarizerManager(config: config)
        let models = try await DiarizerModels.downloadIfNeeded()
        diarizer.initialize(models: models)
        let result = try diarizer.performCompleteDiarization(samples, sampleRate: 16000)
        return result.segments.map {
            SpeakerSpan(speaker: $0.speakerId,
                        start: Double($0.startTimeSeconds),
                        end: Double($0.endTimeSeconds))
        }
    }

    /// Decode any audio file to the 16 kHz mono floats the diarizer expects.
    private static func readMono16k(url: URL) throws -> [Float] {
        let file = try AVAudioFile(forReading: url)
        let inFormat = file.processingFormat
        guard let outFormat = AVAudioFormat(commonFormat: .pcmFormatFloat32,
                                            sampleRate: 16000,
                                            channels: 1,
                                            interleaved: false),
              let converter = AVAudioConverter(from: inFormat, to: outFormat),
              let inBuffer = AVAudioPCMBuffer(pcmFormat: inFormat, frameCapacity: 65536)
        else { return [] }

        var samples: [Float] = []
        let ratio = 16000.0 / inFormat.sampleRate
        let outCapacity = AVAudioFrameCount(Double(65536) * ratio) + 32

        while true {
            guard let outBuffer = AVAudioPCMBuffer(pcmFormat: outFormat, frameCapacity: outCapacity) else { break }
            var reachedEnd = false
            var conversionError: NSError?
            let status = converter.convert(to: outBuffer, error: &conversionError) { _, outStatus in
                do {
                    inBuffer.frameLength = 0
                    try file.read(into: inBuffer)
                    if inBuffer.frameLength == 0 {
                        reachedEnd = true
                        outStatus.pointee = .endOfStream
                        return nil
                    }
                    outStatus.pointee = .haveData
                    return inBuffer
                } catch {
                    reachedEnd = true
                    outStatus.pointee = .endOfStream
                    return nil
                }
            }
            if let channel = outBuffer.floatChannelData?[0], outBuffer.frameLength > 0 {
                samples.append(contentsOf: UnsafeBufferPointer(start: channel, count: Int(outBuffer.frameLength)))
            }
            if reachedEnd || status == .endOfStream || conversionError != nil { break }
        }
        return samples
    }
}
#else
// A #warning rather than silence. `canImport` failing would make every call site
// vanish and the app would still build clean — which is precisely the false green
// that cost a whole morning on 2026-08-20. If diarization is meant to be on and
// this fires, the package is not linked.
#warning("FluidAudio not linked — recordings will transcribe but not separate speakers.")
#endif
#endif  // os(iOS)
