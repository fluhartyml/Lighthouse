//
//  Note.swift
//  Lighthouse
//
//  A note that lives ONCE and is pointed at from wherever it appears.
//
//  Michael, 2026-08-20: "notes should work like a vault." That sentence decided
//  the shape — a note is stored the way a photo is stored, not the way a text
//  field is stored. Everything else fell out of it:
//
//    • A record holds a LIST of notes, not one box. A journal points at a list of
//      photos, so a record points at a list of notes.
//    • The same note can sit in two places. A note about a medication belongs on
//      the doctor's card AND in the Notes folder; today you have to pick one.
//    • Reference counting applies. Delete a note off one record and it survives
//      while another still points at it. Last pointer out deletes it, after a
//      warning that says where it is disappearing from. No trash.
//
//  WHY THIS HAD TO EXIST: a note was never a thing in this app. It was three
//  separate strings — one box on every record, one inside each logged
//  interaction, one on each dated entry. Michael's own vault showed the cost: on
//  17 August he wrote down why he was going to the doctor, and that sentence was
//  findable only by opening that contact and scrolling to Interactions. In a
//  memory aid, the one place a thought is guaranteed to be lost is inside a
//  record you have to remember to open.
//
//  Every stored property is defaulted so this model mirrors to CloudKit, same
//  rule as MediaAsset.
//

import Foundation
import SwiftData

@Model
final class Note: Identifiable {
    var id: UUID = UUID()

    /// Optional, and it stays optional — Michael, 2026-08-20: "yes as they are and
    /// how it does now." A note written in a Notes folder gets a title; a note
    /// jotted onto an interaction is never asked for one.
    var title: String = ""
    var body: String = ""

    var dateCreated: Date = Date()
    var dateModified: Date = Date()

    /// Where this note came from, in words — "Roberts Wilmer · Medical", "Called
    /// on 17 Aug". Shown on every row of All Notes so the list is navigable
    /// rather than a soup of loose text, and editable, because Michael asked for
    /// it to be (locked 2026-08-19).
    var origin: String = ""
    var originIcon: String = "note.text"

    // MARK: - Recording (Michael's Transcript Keeper port, 2026-08-20)
    //
    // A note can carry a recording. The FILE NAME is stored, not the bytes: the
    // audio lives on disk via NoteAudioStore, committed the instant recording
    // stops and before transcription is attempted, because the recording is
    // irreplaceable and the transcript is regenerable.
    //
    // `transcript` being empty while `audioFileName` is not is a normal, expected
    // state — it means "you have the audio, transcript pending", which is the
    // degraded outcome the design aims for instead of losing anything.

    /// File name of this note's recording within NoteAudioStore, if it has one.
    var audioFileName: String = ""
    /// Seconds of audio captured.
    var audioDurationSeconds: Double = 0
    /// The transcript, once produced. Re-runnable against the saved file.
    var transcript: String = ""
    /// Why the last transcription attempt did not produce text, if it did not.
    /// Shown to the user rather than swallowed — a silent failure is what cost
    /// Michael his doctor's visit transcript on 17 August.
    var transcriptError: String = ""

    /// What the user has renamed each detected speaker to, e.g. "Speaker 1" →
    /// "Dr. Burns". JSON, CloudKit-safe.
    ///
    /// THIS IS WHY AN OVER-SPLIT IS SURVIVABLE. Michael, 2026-08-20: "the third
    /// person split was an annoyance that could have easily been corrected by the
    /// user, not a disqualifier for at least trying." Because the labels are his to
    /// change, the diarizer is allowed to be imperfect — it proposes, he decides,
    /// which is the same arrangement as everywhere else in this app.
    var speakerNamesJSON: String = ""

    var speakerNames: [String: String] {
        get {
            guard let data = speakerNamesJSON.data(using: .utf8),
                  let map = try? JSONDecoder().decode([String: String].self, from: data)
            else { return [:] }
            return map
        }
        set {
            speakerNamesJSON = (try? JSONEncoder().encode(newValue))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
    }

    /// The generic labels the transcript actually used, in order, so the rename
    /// screen can list them without re-running anything.
    var detectedSpeakersJSON: String = ""

    var detectedSpeakers: [String] {
        get {
            guard let data = detectedSpeakersJSON.data(using: .utf8),
                  let arr = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return arr
        }
        set {
            detectedSpeakersJSON = (try? JSONEncoder().encode(newValue))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
    }

    var hasAudio: Bool { !audioFileName.isEmpty }

    /// What the note is displayed as when it has no title of its own: its first
    /// line. Keeps every row of the master list readable without forcing a title
    /// onto a jotting that does not want one.
    var displayTitle: String {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.isEmpty { return t }
        let firstLine = body
            .split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        return firstLine.isEmpty ? "Untitled note" : firstLine
    }

    var isEmpty: Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    init(title: String = "",
         body: String = "",
         origin: String = "",
         originIcon: String = "note.text") {
        self.id = UUID()
        self.title = title
        self.body = body
        self.origin = origin
        self.originIcon = originIcon
        self.dateCreated = Date()
        self.dateModified = Date()
    }
}
