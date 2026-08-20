//
//  NoteRecorderView.swift
//  Lighthouse
//
//  The fourth capture button. Library, Camera and Scan are not three features —
//  they are three answers to "how do I get something into this note?" (Michael,
//  2026-08-20). Recording is simply the fourth, so it needed no new record type,
//  no new folder and no new screen concept.
//
//  TWO THINGS ARE CARRIED OVER FROM THE EXAM ROOM, and both are his, not mine:
//
//  1. THE CONSPICUOUS RECORDING INDICATOR — a red dot, the word "Recording", a red
//     level meter, a red button. Verified present in Transcription Keeper and
//     ported as-is. It must never become subtle: Apple's agreement §3.3.3(A)
//     requires a conspicuous indicator and forbids an app designed for discreet
//     capture, and Michael satisfied that rule BY INSTINCT before either of us
//     knew it existed — phone face-up on the desk, screen visible to his doctor.
//     His behaviour is the design requirement.
//
//  2. THE SENSITIVITY SLIDER STAYS ON THIS SCREEN. He set the gain in the room,
//     against the actual hallway noise, seconds before recording. A threshold
//     buried in Settings cannot be set against the noise you are actually in.
//
//  AND THE ORDERING RULE: the audio is committed to durable storage the instant
//  recording stops, BEFORE transcription is attempted. Transcription can then fail
//  and the recording is still there — "you have the audio, transcript pending",
//  never nothing. That is the fail-safe principle as product design, and it is
//  what went wrong on 17 August.
//

#if os(iOS)
import SwiftUI
import SwiftData

struct NoteRecorderView: View {
    /// The note the recording attaches to.
    @Bindable var note: Note

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var recorder = NoteAudioRecorder()
    @State private var isTranscribing = false
    /// How many voices to expect. THE knob that stops the over-split Michael saw in
    /// the spike, and it belongs on this screen rather than in a config file
    /// because he is the one who knows how many people are in the room.
    @State private var expectedSpeakers = 2

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                indicator
                meter
                sensitivity
                speakerCount
                Spacer()
                recordButton
                if let error = recorder.errorMessage {
                    Text(error)
                        .font(.system(size: 15))
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(24)
            .resizingNavigationTitle("Record")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") { finish() }
                }
            }
            .onAppear { recorder.noteID = note.id }
            .interactiveDismissDisabled(recorder.isSessionActive)
        }
    }

    // MARK: - The indicator that may never become subtle

    private var indicator: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(recorder.isCapturing ? Color.red : Color.orange)
                .frame(width: 18, height: 18)
            Text(recorder.isSessionActive
                 ? (recorder.isCapturing ? "Recording" : "Listening…")
                 : "Ready")
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(recorder.isCapturing ? .red : (recorder.isSessionActive ? .orange : .secondary))
        }
        .padding(.top, 8)
    }

    private var meter: some View {
        VStack(spacing: 6) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary)
                    Capsule()
                        .fill(recorder.isCapturing ? Color.red : Color.orange)
                        .frame(width: geo.size.width * CGFloat(min(max(recorder.currentLevel, 0), 1)))
                }
            }
            .frame(height: 16)
            HStack {
                Text("Captured \(time(recorder.capturedDuration))")
                Spacer()
                Text("Session \(time(recorder.sessionDuration))")
            }
            .font(.system(size: 15))
            .foregroundStyle(.secondary)
        }
    }

    /// On this screen, never in Settings — see the header.
    private var sensitivity: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Sensitivity")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.secondary)
            Slider(value: $recorder.threshold, in: 0...1)
            Text("Audio quieter than this is treated as background and skipped. Set it against the room you are actually in.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
    }

    private var speakerCount: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("People talking")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.secondary)
            Stepper(value: $expectedSpeakers, in: 1...8) {
                Text(expectedSpeakers == 1 ? "Just me" : "\(expectedSpeakers) people")
                    .font(.system(size: 18))
            }
            Text("Used to tell voices apart in the transcript. You can rename or correct the speakers afterwards.")
                .font(.system(size: 14))
                .foregroundStyle(.secondary)
        }
        .disabled(recorder.isSessionActive)
    }

    private var recordButton: some View {
        Button(action: toggle) {
            ZStack {
                Circle()
                    .fill(Color.red.opacity(recorder.isSessionActive ? 1.0 : 0.8))
                    .frame(width: 96, height: 96)
                Image(systemName: recorder.isSessionActive ? "stop.fill" : "mic.fill")
                    .font(.system(size: 38, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .buttonStyle(.plain)
        .disabled(isTranscribing)
    }

    // MARK: - Actions

    private func toggle() {
        if recorder.isSessionActive {
            stopAndKeep()
        } else {
            recorder.startRecording()
        }
    }

    /// Stop, KEEP THE AUDIO FIRST, then try to transcribe.
    private func stopAndKeep() {
        guard let url = recorder.stopRecording() else { return }

        // 1. The irreplaceable half, committed before anything can go wrong.
        note.audioFileName = url.lastPathComponent
        note.audioDurationSeconds = recorder.capturedDuration
        note.transcriptError = ""
        note.dateModified = Date()

        // 2. The regenerable half. If this fails, the recording is still there and
        //    the transcript can be re-run later against the saved file.
        isTranscribing = true
        Task {
            defer { isTranscribing = false }
            do {
                let tokens = try await NoteTranscriptionService.timedTokens(fileAt: url)

                // WHO said it, not just what. Diarization is attempted, and a
                // failure here does NOT lose the transcript — the words fall back
                // to a single unattributed speaker, because words without speakers
                // still beat no words. Same ordering rule as the audio itself.
                var spans: [SpeakerSpan] = []
                #if canImport(FluidAudio)
                do {
                    spans = try await NoteDiarizationService.diarize(fileAt: url,
                                                                     expectedSpeakers: expectedSpeakers)
                } catch {
                    note.transcriptError = "Speakers could not be separated: \(error.localizedDescription)"
                }
                #endif

                let laid = NoteTranscriptionService.layOutDetectingSpeakers(
                    tokens: tokens, spans: spans, names: note.speakerNames)
                note.transcript = laid.text
                note.detectedSpeakers = laid.speakers
                if note.body.isEmpty { note.body = laid.text }
                note.dateModified = Date()
            } catch {
                note.transcriptError = error.localizedDescription
            }
        }
    }

    private func finish() {
        if recorder.isSessionActive { stopAndKeep() }
        dismiss()
    }

    private func time(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
#endif
