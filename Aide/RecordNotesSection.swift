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

struct RecordNotesSection: View {
    @Bindable var item: VaultItem
    let label: String
    /// Receipts keep a monospaced, column-preserved dump.
    let monospaced: Bool

    @Environment(\.modelContext) private var modelContext
    @Query private var allNotes: [Note]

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

            // Only from the SECOND note onward does this look like a list.
            ForEach(notes.dropFirst()) { note in
                NoteRow(note: note) { remove(note) }
            }

            Button {
                item.appendNote(body: "", in: modelContext)
            } label: {
                Label("Add another note", systemImage: "note.text.badge.plus")
                    .font(.system(size: 17, weight: .medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.tint)
            .padding(.top, 2)
        }
        // Migrates this record's legacy note string the first time it is read.
        // Nothing to re-type, no bulk pass, and it runs once.
        .onAppear { item.adoptNoteReferences(in: modelContext) }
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
                .font(.system(size: 17, weight: .semibold))
                .textFieldStyle(.plain)
            TextEditor(text: $note.body)
                .font(.system(size: 18))
                .frame(minHeight: 80)
                .scrollContentBackground(.hidden)
            HStack {
                Spacer()
                Button(role: .destructive) { confirmingRemove = true } label: {
                    Label("Remove", systemImage: "trash")
                        .font(.system(size: 15))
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
