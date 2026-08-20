//
//  MasterNoteLibrary.swift
//  Lighthouse
//
//  The single source of truth for every note in Lighthouse. Deliberately the same
//  shape as MasterPhotoLibrary, because Michael asked for exactly that — "notes
//  should work like a vault" (2026-08-20) — and because one pattern learned once
//  and applied twice is the whole argument for it. Semantics, and they are the
//  photo semantics word for word:
//    • write a note anywhere → stored once here, the record references its id
//    • remove from a record  → drops the reference only, if anything else points at it
//    • last reference gone   → the real delete, after a warning naming where it goes
//    • delete a record       → its notes survive if another record still points at them
//

import Foundation
import SwiftData

enum MasterNoteLibrary {
    /// Store a note once and return it. Callers reference `note.id`.
    @discardableResult
    static func store(title: String = "",
                      body: String,
                      origin: String = "",
                      originIcon: String = "note.text",
                      in context: ModelContext) -> Note {
        let note = Note(title: title, body: body, origin: origin, originIcon: originIcon)
        context.insert(note)
        return note
    }

    /// Resolve reference ids to Notes in the SAME order, skipping any that no
    /// longer exist — a reference to a deleted note resolves to nothing rather
    /// than to a stale object.
    static func notes(for ids: [UUID], in context: ModelContext) -> [Note] {
        guard !ids.isEmpty else { return [] }
        let all = (try? context.fetch(FetchDescriptor<Note>())) ?? []
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return ids.compactMap { byID[$0] }
    }

    /// Every record that points at this note. The basis of reference counting, and
    /// of telling the user where a note will disappear from before it does.
    ///
    /// A note can be pointed at three ways, and ALL THREE have to count or the
    /// counting lies: a record's own note list, a logged interaction, or a dated
    /// entry. Missing one would mean a note still in use getting deleted as an
    /// orphan — the exact "destruction at a distance" the counting exists to stop.
    static func holders(of noteID: UUID, in context: ModelContext) -> [VaultItem] {
        let all = (try? context.fetch(FetchDescriptor<VaultItem>())) ?? []
        return all.filter { item in
            item.noteIDs.contains(noteID)
                || item.interactions.contains { $0.noteID == noteID }
                || item.significantDates.contains { $0.noteID == noteID }
        }
    }

    /// How many records point at this note.
    static func referenceCount(of noteID: UUID, in context: ModelContext) -> Int {
        holders(of: noteID, in: context).count
    }

    /// Drop one record's reference, and delete the note itself only when nothing
    /// points at it any more. "Last one out turns off the lights" — Michael's rule
    /// for photos, applied unchanged so there is one rule to learn, not two.
    ///
    /// Returns true when the note itself was deleted, so the caller can say so.
    @discardableResult
    static func removeReference(_ noteID: UUID,
                                from item: VaultItem,
                                in context: ModelContext) -> Bool {
        item.noteIDs.removeAll { $0 == noteID }
        guard referenceCount(of: noteID, in: context) == 0 else { return false }
        if let note = notes(for: [noteID], in: context).first {
            if !note.audioFileName.isEmpty {
                NoteAudioStore.delete(fileName: note.audioFileName)
            }
            context.delete(note)
        }
        return true
    }

    /// Delete a note outright, wherever it appears. Used by the master list, where
    /// deleting means deleting — the same way removing a photo in "All Photos" is
    /// the real delete rather than an unfiling.
    static func delete(_ note: Note, in context: ModelContext) {
        let id = note.id
        // Take the recording with it. Nothing else can reach that file once the
        // note is gone, so leaving it behind is a slow leak of the largest thing
        // this app stores — Michael spotted it by asking what happens to the audio.
        if !note.audioFileName.isEmpty {
            NoteAudioStore.delete(fileName: note.audioFileName)
        }
        for holder in holders(of: id, in: context) {
            holder.noteIDs.removeAll { $0 == id }
            holder.interactions = holder.interactions.map {
                var i = $0; if i.noteID == id { i.noteID = nil }; return i
            }
            holder.significantDates = holder.significantDates.map {
                var d = $0; if d.noteID == id { d.noteID = nil }; return d
            }
        }
        context.delete(note)
    }
}
