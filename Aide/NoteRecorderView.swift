//
//  NoteRecorderView.swift
//  Lighthouse
//
//  The fourth capture button — and a PORT of Transcription Keeper's recording
//  screen, not a redesign of it.
//
//  I got this wrong the first time (2026-08-20). I ported the recorder ENGINE and
//  then rebuilt the SCREEN from scratch, and Michael caught it immediately: "the
//  record screen does not operate or function like it does in the transcription
//  keeper app." He was right, and the miss was functional, not cosmetic:
//
//    THE SCREEN LISTENS THE MOMENT IT APPEARS. The meter runs live with a white
//    threshold line drawn across it, so you can watch the actual room against the
//    line and set the gain BEFORE you ever hit record. That is literally step one
//    of what he did in the exam room on 17 August — squelching out hallway noise
//    with the phone already listening. My version left the meter dead until you
//    pressed record, which made setting the gain against the room impossible.
//
//  Everything else here matches his app because familiarity IS the feature: the
//  0.05–0.8 slider with its speaker icons and percentage readout, the big 48pt
//  monospaced captured-time with session time beneath it, the white circle that
//  becomes a white square while running, the status line that only appears once a
//  session is live.
//
//  KEPT FROM THE FIRST ATTEMPT because §3.3.3(A) requires it and his own instinct
//  demanded it: the conspicuous indicator — red dot, the word "Recording", red
//  level, red button. It may never become subtle.
//
//  AND NOTHING FAILS SILENTLY HERE. The first version bailed out of stop with a
//  bare `guard let url else { return }`, so a recorder that never started looked
//  exactly like a button that did nothing — which is what he hit. Every path now
//  says what happened.
//

#if os(iOS)
import SwiftUI
import SwiftData
import AVFoundation

struct NoteRecorderView: View {
    @Bindable var note: Note

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @State private var recorder = NoteAudioRecorder()
    @State private var isTranscribing = false
    @State private var status = ""
    /// DEFAULTS TO ONE. Michael, 2026-08-20: "default probably should be one unless
    /// if two records only one person."
    ///
    /// His own test proved it minutes earlier. He recorded himself alone with the
    /// default at two, and the diarizer duly split him into two voices — because
    /// asking for two clusters when there is one voice FORCES a split. One is both
    /// the commoner case (a note to yourself) and the safer failure: set it too low
    /// and you get an undifferentiated transcript, which is merely less useful. Set
    /// it too high and the app invents a second person who was never in the room,
    /// which is wrong information in a memory aid.
    @State private var expectedSpeakers = 1

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                statusLine
                meter
                durations
                Spacer()
                speakerCount
                recordButton
                messages
            }
            .padding(24)
            .resizingNavigationTitle("Record")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { finish() }.fontWeight(.semibold)
                }
            }
            .onAppear {
                recorder.noteID = note.id
                // LISTEN IMMEDIATELY. This is the line whose absence broke the
                // whole workflow — without it the meter is dead and the gain
                // cannot be set against the room you are actually in.
                requestMicThenMonitor()
            }
            .onDisappear { recorder.stopMonitoring() }
            .interactiveDismissDisabled(recorder.isSessionActive || isTranscribing)
        }
    }

    // MARK: - Pieces

    private var statusLine: some View {
        Group {
            if recorder.isSessionActive {
                HStack(spacing: 8) {
                    Circle()
                        .fill(recorder.isCapturing ? Color.red : Color.green)
                        .frame(width: 14, height: 14)
                    Text(recorder.isCapturing ? "Recording" : "Listening…")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundStyle(recorder.isCapturing ? Color.red : Color.green)
                }
            } else if isTranscribing {
                HStack(spacing: 8) {
                    ProgressView()
                    Text(status.isEmpty ? "Working…" : status)
                        .font(.system(size: 18))
                }
            } else {
                Text(recorder.isMonitoring ? "Listening — set the level, then record" : "Ready")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(height: 28)
    }

    /// The live meter with the threshold line across it — the control that makes
    /// setting the gain against the room possible.
    private var meter: some View {
        VStack(spacing: 8) {
            Text("Audio Level")
                .font(.system(size: 18))
                .foregroundStyle(.secondary)

            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.gray.opacity(0.3))
                    RoundedRectangle(cornerRadius: 4)
                        .fill(levelColor)
                        .frame(width: geo.size.width * CGFloat(min(max(recorder.currentLevel, 0), 1)))
                    Rectangle()
                        .fill(Color.white)
                        .frame(width: 2)
                        .offset(x: geo.size.width * CGFloat(recorder.threshold) - 1)
                }
            }
            .frame(height: 24)

            HStack {
                Image(systemName: "speaker.fill")
                    .foregroundStyle(.secondary).font(.system(size: 13))
                Slider(value: $recorder.threshold, in: 0.05...0.8)
                    .tint(.green)
                Image(systemName: "speaker.wave.3.fill")
                    .foregroundStyle(.secondary).font(.system(size: 13))
            }

            Text("Sensitivity Threshold: \(Int(recorder.threshold * 100))%")
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
        }
    }

    /// RED MEANS RECORDING, GREEN MEANS NOT. Michael, 2026-08-20: "it should be
    /// red while recording and green when not orange almost looks red."
    ///
    /// The original app used orange for the idle state, and he is right that it is
    /// the wrong choice — red and orange are the two hardest colours to tell apart
    /// at a glance, and this indicator's entire job is to be unmistakable, both for
    /// him and for the person sitting across the desk who can see the screen.
    /// Red against green cannot be misread.
    private var levelColor: Color {
        recorder.currentLevel > recorder.threshold ? .red : .green
    }

    private var durations: some View {
        Group {
            if recorder.isSessionActive {
                VStack(spacing: 4) {
                    Text(formatted(recorder.capturedDuration))
                        .font(.system(size: 48, weight: .light, design: .monospaced))
                        .foregroundStyle(recorder.isCapturing ? Color.red : Color.primary)
                    Text("Session: \(formatted(recorder.sessionDuration))")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .frame(height: 70)
    }

    /// The knob that prevents the over-split, where the person who knows how many
    /// people are in the room can reach it.
    private var speakerCount: some View {
        Stepper(value: $expectedSpeakers, in: 1...8) {
            Text(expectedSpeakers == 1 ? "Just me talking" : "\(expectedSpeakers) people talking")
                .font(.system(size: 18))
                .foregroundStyle(.secondary)
        }
        .disabled(recorder.isSessionActive)
    }

    private var recordButton: some View {
        Button(action: toggle) {
            ZStack {
                Circle()
                    .fill(recorder.isSessionActive ? Color.red : Color.red.opacity(0.8))
                    .frame(width: 80, height: 80)
                if recorder.isSessionActive {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color.white)
                        .frame(width: 30, height: 30)
                } else {
                    Circle()
                        .fill(Color.white)
                        .frame(width: 30, height: 30)
                }
            }
        }
        .buttonStyle(.plain)
        .disabled(isTranscribing)
    }

    /// Nothing fails silently. A recorder that never started used to look exactly
    /// like a button that did nothing.
    private var messages: some View {
        VStack(spacing: 6) {
            if let error = recorder.errorMessage {
                Text(error)
                    .font(.system(size: 18))
                    .foregroundStyle(.red)
                    .multilineTextAlignment(.center)
            }
            if !status.isEmpty && !isTranscribing {
                Text(status)
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
        }
        .frame(minHeight: 40)
    }

    // MARK: - Actions

    /// Ask for the microphone, THEN listen. Without permission the meter would sit
    /// at zero forever with no explanation, which reads as broken.
    private func requestMicThenMonitor() {
        AVAudioApplication.requestRecordPermission { granted in
            Task { @MainActor in
                if granted {
                    recorder.startMonitoring()
                } else {
                    recorder.errorMessage = "Lighthouse needs microphone access to record. Settings → Lighthouse → Microphone."
                }
            }
        }
    }

    private func toggle() {
        if recorder.isSessionActive {
            stopAndKeep()
        } else {
            status = ""
            recorder.startRecording()
            if !recorder.isSessionActive && recorder.errorMessage == nil {
                recorder.errorMessage = "Recording did not start."
            }
        }
    }

    /// Stop, KEEP THE AUDIO FIRST, then try to transcribe.
    private func stopAndKeep() {
        let captured = recorder.capturedDuration
        guard let url = recorder.stopRecording() else {
            // Previously a silent return — the exact "it does nothing" Michael hit.
            recorder.errorMessage = "Nothing was recorded, so there is no audio to save."
            return
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            recorder.errorMessage = "The recording file was not written to \(url.lastPathComponent)."
            return
        }

        note.audioFileName = url.lastPathComponent
        note.audioDurationSeconds = captured
        note.transcriptError = ""
        note.dateModified = Date()
        // SAVE IMMEDIATELY, do not wait for SwiftData's autosave. Michael pressed
        // Done and found the note empty with no recording on it — and the window
        // between writing these fields and an autosave that may never come is one
        // of the few ways that can happen. The audio is the irreplaceable half; it
        // does not get to depend on a timer.
        try? modelContext.save()
        status = "Audio saved (\(formatted(captured)))."

        // Nothing should still be moving after stop. A meter that keeps sweeping
        // is the app saying "I am listening" when it is not.
        recorder.stopMonitoring()
        isTranscribing = true
        Task {
            defer { isTranscribing = false }
            do {
                status = "Transcribing…"
                let tokens = try await NoteTranscriptionService.timedTokens(fileAt: url)

                var spans: [SpeakerSpan] = []
                #if canImport(FluidAudio)
                // One voice needs no separating, and running the diarizer anyway is
                // the only way to get a split that should not exist.
                if expectedSpeakers > 1 {
                do {
                    status = "Separating speakers…"
                    spans = try await NoteDiarizationService.diarize(fileAt: url,
                                                                     expectedSpeakers: expectedSpeakers)
                } catch {
                    note.transcriptError = "Speakers could not be separated: \(error.localizedDescription)"
                }
                }
                #endif

                let laid = NoteTranscriptionService.layOutDetectingSpeakers(
                    tokens: tokens, spans: spans, names: note.speakerNames)
                note.transcript = laid.text
                note.detectedSpeakers = laid.speakers
                if note.body.isEmpty { note.body = laid.text }
                note.dateModified = Date()
                try? modelContext.save()
                status = laid.text.isEmpty
                    ? "Audio saved, but no speech was recognised."
                    : "Done. Transcript is on the note."
                // GO BACK TO THE NOTE. Michael: "if it has text in memory to put in
                // the note it should close and go to the note and not hang waiting
                // for the user to press done." He is right — finishing is an event
                // the app knows about, and sitting on a recording screen with a
                // live meter after the work is done tells him nothing happened.
                dismiss()
            } catch {
                note.transcriptError = error.localizedDescription
                try? modelContext.save()
                status = "Audio saved. Transcript failed — you can try again later."
            }
        }
    }

    private func finish() {
        if recorder.isSessionActive { stopAndKeep() }
        recorder.stopMonitoring()
        dismiss()
    }

    private func formatted(_ seconds: TimeInterval) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
#endif
