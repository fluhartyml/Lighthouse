//
//  NoteAudioRecorder.swift
//  Lighthouse
//
//  PORTED, ALMOST UNCHANGED, from Michael's own Transcription Keeper (which is
//  live on the App Store) — SmartAudioRecorder.swift. Renamed for this app and
//  guarded for iOS; the recording behaviour is his, and it is his because it
//  already works and he already knows how it behaves.
//
//  The part that matters most is the SENSITIVITY THRESHOLD, and it matters for a
//  reason he demonstrated rather than described: on 17 August he set the gain IN
//  THE EXAM ROOM, against the actual hallway noise, seconds before recording —
//  using the slider that sits on the RECORDING screen, not buried in a settings
//  page. That placement is a requirement of the port, not a detail of it.
//

#if os(iOS)
import AVFoundation
import Foundation

/// Smart audio recorder with level metering for threshold-based recording.
/// Monitors audio levels in real-time to support voice activity detection.
/// Only records when audio exceeds user-set threshold - skips silence automatically.
@MainActor
@Observable
class NoteAudioRecorder: NSObject {

    // MARK: - Published State

    /// Whether a recording session is active (listening for audio)
    var isSessionActive = false

    /// Whether currently capturing audio (above threshold)
    var isCapturing = false

    /// Current audio level (0.0 to 1.0, normalized from dB)
    var currentLevel: Float = 0.0

    /// User-adjustable threshold (0.0 to 1.0) - audio below this is ignored
    var threshold: Float = 0.15

    /// URL of the last recorded audio file
    var recordingURL: URL?

    /// The note this recording belongs to, so the file is named for it on disk
    /// and is identifiable without the database.
    var noteID: UUID?

    /// Error message if recording fails
    var errorMessage: String?

    /// Total session duration (listening time)
    var sessionDuration: TimeInterval = 0

    /// Actual captured audio duration (above threshold)
    var capturedDuration: TimeInterval = 0

    // MARK: - Legacy compatibility
    var isRecording: Bool { isSessionActive }
    var recordingDuration: TimeInterval { capturedDuration }

    // MARK: - Private Properties

    private var audioRecorder: AVAudioRecorder?
    private var levelTimer: Timer?
    private var durationTimer: Timer?
    private var gracePeriodTimer: Timer?

    /// Grace period in seconds - keeps recording briefly after level drops
    private let gracePeriod: TimeInterval = 0.8

    // MARK: - Recording Settings

    /// Audio format settings optimized for speech transcription
    private var recordingSettings: [String: Any] {
        [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue
        ]
    }

    // MARK: - Public Methods

    /// Whether monitoring audio levels (without recording)
    var isMonitoring = false

    private var monitorRecorder: AVAudioRecorder?

    /// Request microphone permission
    func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission { granted in
                continuation.resume(returning: granted)
            }
        }
    }

    /// Start monitoring audio levels (for threshold preview, no recording)
    func startMonitoring() {
        guard !isMonitoring, !isSessionActive else { return }

        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.playAndRecord, mode: .default)
            try audioSession.setActive(true)
        } catch {
            print("Failed to set up audio session for monitoring: \(error)")
            return
        }

        // Create a dummy recorder just for metering
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("monitor.m4a")
        do {
            monitorRecorder = try AVAudioRecorder(url: tempURL, settings: recordingSettings)
            monitorRecorder?.isMeteringEnabled = true
            monitorRecorder?.record()
            isMonitoring = true
            startMonitoringMeters()
        } catch {
            print("Failed to create monitor recorder: \(error)")
        }
    }

    /// Stop monitoring audio levels
    func stopMonitoring() {
        guard isMonitoring else { return }

        monitorRecorder?.stop()
        monitorRecorder = nil
        isMonitoring = false
        stopMonitoringMeters()
        currentLevel = 0

        // Clean up temp file
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("monitor.m4a")
        try? FileManager.default.removeItem(at: tempURL)

        if !isSessionActive {
            try? AVAudioSession.sharedInstance().setActive(false)
        }
    }

    private func startMonitoringMeters() {
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateMonitorLevel()
            }
        }
    }

    private func stopMonitoringMeters() {
        levelTimer?.invalidate()
        levelTimer = nil
    }

    private func updateMonitorLevel() {
        guard let recorder = monitorRecorder, isMonitoring else {
            currentLevel = 0
            return
        }

        recorder.updateMeters()
        let dB = recorder.averagePower(forChannel: 0)

        let minDB: Float = -50
        let maxDB: Float = 0
        let normalizedLevel = max(0, min(1, (dB - minDB) / (maxDB - minDB)))

        currentLevel = normalizedLevel
    }

    /// Start a recording session - listens for audio above threshold
    func startRecording() {
        errorMessage = nil

        // Stop monitoring if active
        if isMonitoring {
            stopMonitoring()
        }

        // Configure audio session
        let audioSession = AVAudioSession.sharedInstance()
        do {
            try audioSession.setCategory(.playAndRecord, mode: .default)
            try audioSession.setActive(true)
        } catch {
            errorMessage = "Failed to set up audio session: \(error.localizedDescription)"
            return
        }

        // CHANGED IN THE PORT, deliberately. The original recorded into
        // FileManager.temporaryDirectory — which iOS is free to purge. For a
        // one-shot, unrepeatable capture like a doctor's visit that is the wrong
        // place to put the only copy, and it is part of why the 17 August
        // recording was at risk. Lighthouse records straight into durable
        // storage, so the file is safe from the first second rather than from
        // whenever something remembers to move it.
        let fileURL: URL
        do {
            fileURL = try NoteAudioStore.newFileURL(for: noteID ?? UUID())
        } catch {
            errorMessage = "Could not prepare a place to save the recording: \(error.localizedDescription)"
            return
        }
        recordingURL = fileURL

        // Create and configure recorder
        do {
            audioRecorder = try AVAudioRecorder(url: fileURL, settings: recordingSettings)
            audioRecorder?.isMeteringEnabled = true
            audioRecorder?.delegate = self

            // Start recording immediately (needed for metering to work)
            // Record continuously, track time above threshold
            if audioRecorder?.record() == true {
                isSessionActive = true
                isCapturing = false
                sessionDuration = 0
                capturedDuration = 0
                startMetering()
                startDurationTimer()
            } else {
                errorMessage = "Failed to start recording"
            }
        } catch {
            errorMessage = "Failed to create recorder: \(error.localizedDescription)"
        }
    }

    /// Stop recording session and return the audio file URL
    func stopRecording() -> URL? {
        guard isSessionActive else { return nil }

        gracePeriodTimer?.invalidate()
        gracePeriodTimer = nil

        audioRecorder?.stop()

        isSessionActive = false
        isCapturing = false
        stopMetering()
        stopDurationTimer()

        // Deactivate audio session
        do {
            try AVAudioSession.sharedInstance().setActive(false)
        } catch {
            print("Failed to deactivate audio session: \(error)")
        }

        // Return URL - recording contains full session
        // capturedDuration shows how much was above threshold
        return recordingURL
    }

    /// Get current audio level in decibels (for threshold comparison)
    func getCurrentDecibelLevel() -> Float {
        guard let recorder = audioRecorder, isSessionActive else { return -160 }
        recorder.updateMeters()
        return recorder.averagePower(forChannel: 0)
    }

    // MARK: - Private Methods

    private func startMetering() {
        // Update levels 20 times per second for smooth UI
        levelTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.updateLevel()
            }
        }
    }

    private func stopMetering() {
        levelTimer?.invalidate()
        levelTimer = nil
        currentLevel = 0
    }

    private func updateLevel() {
        guard let recorder = audioRecorder, isSessionActive else {
            currentLevel = 0
            return
        }

        recorder.updateMeters()
        let dB = recorder.averagePower(forChannel: 0)

        // Convert dB to normalized 0-1 range
        // Typical range: -160 dB (silence) to 0 dB (max)
        // We'll use -50 dB as practical silence threshold
        let minDB: Float = -50
        let maxDB: Float = 0
        let normalizedLevel = max(0, min(1, (dB - minDB) / (maxDB - minDB)))

        currentLevel = normalizedLevel

        // Threshold-based capture tracking
        if normalizedLevel >= threshold {
            if !isCapturing {
                isCapturing = true
            }
            // Cancel any pending stop
            gracePeriodTimer?.invalidate()
            gracePeriodTimer = nil
        } else if isCapturing {
            // Use grace period before marking as not capturing
            if gracePeriodTimer == nil {
                gracePeriodTimer = Timer.scheduledTimer(withTimeInterval: gracePeriod, repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        guard let self = self, self.isSessionActive else { return }
                        if self.currentLevel < self.threshold {
                            self.isCapturing = false
                        }
                    }
                }
            }
        }
    }

    private func startDurationTimer() {
        durationTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self = self, self.isSessionActive else { return }
                self.sessionDuration += 0.1
                if self.isCapturing {
                    self.capturedDuration += 0.1
                }
            }
        }
    }

    private func stopDurationTimer() {
        durationTimer?.invalidate()
        durationTimer = nil
    }
}

// MARK: - AVAudioRecorderDelegate

extension NoteAudioRecorder: AVAudioRecorderDelegate {
    nonisolated func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        Task { @MainActor in
            if !flag {
                errorMessage = "Recording finished unsuccessfully"
            }
        }
    }

    nonisolated func audioRecorderEncodeErrorDidOccur(_ recorder: AVAudioRecorder, error: Error?) {
        Task { @MainActor in
            if let error = error {
                errorMessage = "Encoding error: \(error.localizedDescription)"
            }
        }
    }
}

#endif
