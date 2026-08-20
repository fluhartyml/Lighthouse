//
//  RecordNotesSection.swift
//  Lighthouse
//
//  The Notes area on a record, once notes became real records.
//
//  THE RULE THAT SHAPED THIS (Michael, 2026-08-20, asked whether the area should
//  open into typing or show a list first): "as it is and does now."
//
//  So nothing about writing a note changes for him. The box is still there, he
//  still taps it and types, and the note is created SILENTLY on the first
//  keystroke — never before, so an untouched record never accumulates an empty
//  note. The list only appears once there is a second note to list. A record that
//  has one note looks exactly like a record did yesterday.
//
//  That matters more than it sounds. The vault model is a real change underneath
//  — a note now lives once and is pointed at — and the whole point of doing it
//  properly is that the person using it should not have to learn anything.
//
//  A named struct, not inline view code on ItemDetailView: inlining is what grew
//  that view's generic type until the Swift runtime could not decode it and the
//  contact card died on device this morning. See ContactFieldRow.swift.
//

import SwiftUI
import SwiftData
import AVFoundation

struct RecordNotesSection: View {
    @Bindable var item: VaultItem
    let label: String
    /// Receipts keep a monospaced, column-preserved dump.
    let monospaced: Bool

    @Environment(\.modelContext) private var modelContext
    @Query private var allNotes: [Note]
    /// The note whose speakers are being renamed.
    @State private var renamingSpeakersOn: Note?

    /// The notes this record points at, in order.
    private var notes: [Note] { item.notes(resolvedFrom: allNotes) }

    /// What the always-visible editor writes into: the record's first note,
    /// brought into existence by the first character typed.
    private var primaryBody: Binding<String> {
        Binding(
            get: { notes.first?.body ?? "" },
            set: { newValue in
                if let first = notes.first {
                    first.body = newValue
                    first.dateModified = Date()
                } else if !newValue.isEmpty {
                    item.appendNote(body: newValue, in: modelContext)
                }
                item.dateModified = Date()
            }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(label)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.secondary)

            TextEditor(text: primaryBody)
                .font(.system(size: monospaced ? 12 : 18,
                              design: monospaced ? .monospaced : .default))
                .frame(minHeight: 120)
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(.ultraThinMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 12))

            // A note carrying a recording says so. Invisible audio is the failure
            // this whole design exists to prevent — on 17 August the recording was
            // fine and Michael had no way to tell.
            ForEach(notes.filter(\.hasAudio)) { note in
                NoteAudioBadge(note: note)
                if !note.detectedSpeakers.isEmpty {
                    Button { renamingSpeakersOn = note } label: {
                        Label("Rename speakers", systemImage: "person.wave.2")
                            .font(.system(size: 18, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }
            }

            // Only from the SECOND note onward does this look like a list.
            ForEach(notes.dropFirst()) { note in
                NoteRow(note: note) { remove(note) }
            }

            Button {
                item.appendNote(body: "", in: modelContext)
            } label: {
                Label("Add another note", systemImage: "note.text.badge.plus")
                    .font(.system(size: 18, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .padding(.top, 2)
        }
        // Migrates this record's legacy note string the first time it is read.
        // Nothing to re-type, no bulk pass, and it runs once.
        .onAppear { item.adoptNoteReferences(in: modelContext) }
        .sheet(item: $renamingSpeakersOn) { note in
            SpeakerNamesView(note: note)
        }
    }

    private func remove(_ note: Note) {
        item.removeNote(note.id, in: modelContext)
    }
}

/// One additional note on a record: editable in place, removable.
///
/// Removing says what it will actually do. If this record is the last one
/// pointing at the note, "Remove" is a delete — so it says so, rather than
/// reading as reversible and not being. Michael's rule for photos, applied here
/// because it is the same rule.
private struct NoteRow: View {
    @Bindable var note: Note
    let onRemove: () -> Void

    @Environment(\.modelContext) private var modelContext
    @State private var confirmingRemove = false

    private var otherHolders: Int {
        max(0, MasterNoteLibrary.referenceCount(of: note.id, in: modelContext) - 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextField("Title (optional)", text: $note.title)
                .font(.system(size: 18, weight: .semibold))
                .textFieldStyle(.plain)
            TextEditor(text: $note.body)
                .font(.system(size: 18))
                .frame(minHeight: 80)
                .scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button(role: .destructive) { confirmingRemove = true } label: {
                    Label("Remove", systemImage: "trash")
                        .font(.system(size: 18))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.red)
            }
        }
        .padding(10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onChange(of: note.body) { _, _ in note.dateModified = Date() }
        .confirmationDialog(removeTitle, isPresented: $confirmingRemove, titleVisibility: .visible) {
            Button(otherHolders == 0 ? "Delete Note" : "Remove", role: .destructive) { onRemove() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(removeMessage)
        }
    }

    private var removeTitle: String {
        otherHolders == 0 ? "Delete this note?" : "Remove this note here?"
    }

    private var removeMessage: String {
        if otherHolders == 0 {
            return "Nothing else points at this note, so removing it here deletes it. This cannot be undone."
        }
        let others = otherHolders == 1 ? "1 other place" : "\(otherHolders) other places"
        return "It stays in \(others), so only this record stops pointing at it."
    }
}


/// What a note with a recording shows: that the audio exists, how long it is, and
/// honestly what happened to the transcript.
///
/// "Transcript pending" is a REAL, EXPECTED state, not an error to hide. The
/// recording is irreplaceable and the transcript is regenerable, so a failed or
/// unfinished transcription degrades to "you have the audio" — and says so, rather
/// than looking like nothing happened, which is exactly how Michael lost an hour
/// on 17 August wondering whether his doctor's visit had recorded at all.
/// The recording on a note, shown as the FILE it is.
///
/// Michael, 2026-08-20: "where it says recording should be the actual audio file
/// and if you long press it should play or also have a share icon."
///
/// He is describing the thing he actually did on 17 August. When the transcription
/// failed he reached for the SHARE SHEET to get the recording out — that was his
/// only escape hatch, and it is how the file survived at all. So sharing is not a
/// convenience here; it is the path he already knows works when something else
/// does not.
///
/// Long-press plays. The share button is always visible rather than hidden behind
/// the same gesture, because a recording you cannot get out of the app is a
/// recording you can lose.
struct NoteAudioBadge: View {
    let note: Note

    @State private var player: AVAudioPlayer?
    @State private var isPlaying = false
    @State private var problem = ""
    @State private var sharing: AudioFileToShare?
    @State private var confirmingDelete = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: isPlaying ? "waveform.circle.fill" : "waveform.circle")
                .font(.system(size: 40))
                .foregroundStyle(.tint)

            VStack(alignment: .leading, spacing: 2) {
                // The actual file, named, because that is what it is.
                Text(note.audioFileName.isEmpty ? "Recording" : note.audioFileName)
                    .font(.system(size: 18, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(subtitle)
                    .font(.system(size: 18))
                    .foregroundStyle(note.transcriptError.isEmpty && problem.isEmpty ? Color.secondary : Color.red)
            }

            Spacer(minLength: 0)

            Button { share() } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 24))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
        }
        .padding(10)
        .background(.ultraThinMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .contentShape(Rectangle())
        // All three actions on ONE gesture. Michael asked for long-press to play,
        // then asked for long-press or swipe to DELETE the audio while keeping the
        // transcript — which collides. A menu resolves it without making him
        // remember which gesture does what, and this row is not in a List so swipe
        // actions are not available to it anyway.
        .contextMenu {
            Button { togglePlay() } label: {
                Label(isPlaying ? "Stop" : "Play", systemImage: isPlaying ? "stop.fill" : "play.fill")
            }
            Button { share() } label: {
                Label("Share Audio", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button(role: .destructive) { confirmingDelete = true } label: {
                Label("Delete Audio", systemImage: "trash")
            }
        }
        .confirmationDialog("Delete the recording?",
                            isPresented: $confirmingDelete,
                            titleVisibility: .visible) {
            Button("Delete Audio", role: .destructive) { deleteAudio() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteWarning)
        }
        .onDisappear { stop() }
        #if os(iOS)
        .sheet(item: $sharing) { file in
            ShareActivityView(items: [file.url])
        }
        #endif
    }

    private var subtitle: String {
        if !problem.isEmpty { return problem }
        if !note.transcriptError.isEmpty { return "Audio saved. \(note.transcriptError)" }
        let length = minutesSeconds
        if note.transcript.isEmpty { return "\(length) · transcript pending. Long-press for options." }
        return isPlaying ? "\(length) · playing." : "\(length) · transcribed. Long-press for options."
    }

    private var minutesSeconds: String {
        let s = Int(note.audioDurationSeconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }

    private var fileURL: URL? { NoteAudioStore.url(forFileName: note.audioFileName) }

    private func togglePlay() {
        if isPlaying { stop(); return }
        guard let url = fileURL else {
            problem = "The audio file is missing from this device."
            return
        }
        do {
            #if os(iOS)
            try AVAudioSession.sharedInstance().setCategory(.playback)
            try AVAudioSession.sharedInstance().setActive(true)
            #endif
            let p = try AVAudioPlayer(contentsOf: url)
            p.prepareToPlay()
            p.play()
            player = p
            isPlaying = true
            problem = ""
        } catch {
            problem = "Could not play the recording: \(error.localizedDescription)"
        }
    }

    private func stop() {
        player?.stop()
        player = nil
        isPlaying = false
    }

    private func share() {
        guard let url = fileURL else {
            problem = "The audio file is missing, so there is nothing to share."
            return
        }
        sharing = AudioFileToShare(url: url)
    }

    /// Delete the audio and KEEP the transcript — Michael, 2026-08-20: "delete the
    /// audio leaving the transcribed text untouched." Sensible: the audio is by far
    /// the largest thing this app stores and the transcript is what he will read.
    ///
    /// But it inverts the rule the whole feature was built on. The recording is
    /// irreplaceable and the transcript is REGENERABLE FROM IT — delete the audio
    /// and that stops being true, so the transcript becomes the irreplaceable thing
    /// and can never be re-run or corrected against the original. The warning says
    /// exactly that, because it is the one consequence he cannot see.
    private var deleteWarning: String {
        note.transcript.isEmpty
            ? "There is no transcript, so deleting the audio deletes the whole recording. This cannot be undone."
            : "The transcript stays. But it can never be re-run or checked against the original again, because the original is what you are deleting. This cannot be undone."
    }

    private func deleteAudio() {
        stop()
        NoteAudioStore.delete(fileName: note.audioFileName)
        note.audioFileName = ""
        note.audioDurationSeconds = 0
        note.dateModified = Date()
    }
}

/// A file being handed to the share sheet.
private struct AudioFileToShare: Identifiable {
    let url: URL
    var id: String { url.path }
}
