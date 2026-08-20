//
//  NoteAudioStore.swift
//  Lighthouse
//
//  Where a recording lives the instant it stops.
//
//  THE RULE, and it comes straight from what went wrong on 17 August: the
//  RECORDING IS IRREPLACEABLE, the TRANSCRIPT IS REGENERABLE. Never make the
//  irreplaceable artifact contingent on the derived one.
//
//  Michael recorded his doctor's visit, the transcription silently failed, and he
//  had to save the audio out by hand through the share sheet — "it didnt save
//  automatically." A doctor's visit is a one-shot, unrepeatable capture, and the
//  app put it at risk by treating the file as a step on the way to a transcript
//  rather than as the thing worth keeping.
//
//  So: the file is committed here the moment recording stops, before transcription
//  is attempted at all. Transcription can then fail, hang, or be declined and the
//  recording is still sitting there — and because the file persists, transcription
//  is RE-RUNNABLE later rather than being a single chance.
//
//  Local storage, in the app's Application Support directory. Not iCloud: Michael
//  reached for iCloud when the transcript failed, and his instinct about DURABILITY
//  was right while his instinct about DESTINATION was not — a recording of another
//  person belongs on the device that made it unless he asks otherwise.
//

import Foundation

enum NoteAudioStore {
    /// The folder holding note recordings, created on first use.
    static func directory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
                                               in: .userDomainMask,
                                               appropriateFor: nil,
                                               create: true)
        let dir = base.appendingPathComponent("NoteRecordings", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// A fresh file URL to record into. Named by the note it belongs to plus the
    /// moment, so a file is identifiable on disk without the database.
    static func newFileURL(for noteID: UUID) throws -> URL {
        let stamp = ISO8601DateFormatter().string(from: Date())
            .replacingOccurrences(of: ":", with: "-")
        return try directory().appendingPathComponent("\(noteID.uuidString)_\(stamp).m4a")
    }

    /// Resolve a stored file name back to its URL, if the file is still there.
    static func url(forFileName name: String) -> URL? {
        guard !name.isEmpty, let dir = try? directory() else { return nil }
        let url = dir.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Delete a recording. Called only when its note is actually gone — a note
    /// that survives keeps its audio, since the audio is the irreplaceable half.
    static func delete(fileName name: String) {
        guard let url = url(forFileName: name) else { return }
        try? FileManager.default.removeItem(at: url)
    }
}
