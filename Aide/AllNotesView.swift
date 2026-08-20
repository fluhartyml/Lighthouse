//
//  AllNotesView.swift
//  Lighthouse
//
//  Every note in the vault, in one list (Michael, 2026-08-19): "so it can list
//  all notes so you dont have to go within every record unless the user wanted."
//
//  The case for it came out of his own vault. On 17 August he wrote a note
//  recording why he was going to the doctor — and that note was findable ONLY by
//  opening that contact and scrolling down to Interactions. For a memory aid that
//  is the wrong shape: the one place a thought is guaranteed to be lost is inside
//  a record you have to remember to open.
//
//  STAGE 2, 2026-08-20. This used to GATHER notes from three different shapes and
//  show them read-only, because a note was three separate strings. Now a note is a
//  real record living once in the master, so this list simply reads the master —
//  and being the master, it edits and deletes rather than only displaying.
//
//  Every row still says where its note came from, and that origin is editable,
//  because Michael asked for it to be (locked 2026-08-19): "yes show where it came
//  from but editable."
//

import SwiftUI
import SwiftData

struct AllNotesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Note.dateModified, order: .reverse) private var notes: [Note]
    @Query private var allItems: [VaultItem]
    @State private var searchText = ""

    private var shown: [Note] {
        guard !searchText.isEmpty else { return notes }
        return notes.filter {
            $0.body.localizedCaseInsensitiveContains(searchText)
                || $0.title.localizedCaseInsensitiveContains(searchText)
                || $0.origin.localizedCaseInsensitiveContains(searchText)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if shown.isEmpty {
                    ContentUnavailableView("No Notes Yet",
                        systemImage: "note.text",
                        description: Text("Anything you write — on a record, a logged interaction, or a date — shows up here."))
                } else {
                    List {
                        ForEach(shown) { note in
                            NavigationLink { MasterNoteEditor(note: note) } label: {
                                AllNotesRow(note: note)
                            }
                        }
                        .onDelete(perform: delete)
                    }
                    .searchable(text: $searchText, prompt: "Search all notes")
                }
            }
            .resizingNavigationTitle("All Notes")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
            // Reading the master is what migrates the vault: every record hands its
            // legacy note text over the first time this list is opened, so nothing
            // waits on the user happening to visit each record.
            .onAppear {
                for item in allItems { item.adoptNoteReferences(in: modelContext) }
            }
        }
    }

    /// Deleting HERE is the real delete, the same way removing a photo in "All
    /// Photos" is the real delete rather than an unfiling. Every record pointing at
    /// the note stops pointing at it.
    private func delete(at offsets: IndexSet) {
        for i in offsets {
            MasterNoteLibrary.delete(shown[i], in: modelContext)
        }
    }
}

/// One row: the note, and where it came from.
private struct AllNotesRow: View {
    let note: Note

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(note.displayTitle)
                .font(.system(size: 18, weight: .semibold))
                .lineLimit(1)
            if !note.body.isEmpty {
                Text(note.body)
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            HStack(spacing: 6) {
                Image(systemName: note.originIcon)
                Text(note.origin.isEmpty ? "Loose note" : note.origin)
                Text("·")
                Text(note.dateModified, format: .dateTime.month(.abbreviated).day().year())
            }
            .font(.system(size: 15))
            .foregroundStyle(.secondary)
        }
        .padding(.vertical, 4)
    }
}

/// Editing a note from the master — including where it says it came from.
private struct MasterNoteEditor: View {
    @Bindable var note: Note
    @Environment(\.modelContext) private var modelContext

    private var holders: Int { MasterNoteLibrary.referenceCount(of: note.id, in: modelContext) }

    var body: some View {
        Form {
            Section("Note") {
                TextField("Title (optional)", text: $note.title)
                    .font(.system(size: 18, weight: .semibold))
                TextEditor(text: $note.body)
                    .font(.system(size: 18))
                    .frame(minHeight: 200)
            }
            Section("Came from") {
                // Editable, because Michael asked for it: the app's guess at where
                // a note came from is a guess, and he should be able to correct it.
                TextField("Where this note came from", text: $note.origin)
                    .font(.system(size: 17))
            }
            Section {
                Text(holders <= 1
                     ? "Nothing else points at this note."
                     : "Appears in \(holders) places.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
            }
        }
        .resizingNavigationTitle(note.displayTitle)
        .onChange(of: note.body) { _, _ in note.dateModified = Date() }
        .onChange(of: note.title) { _, _ in note.dateModified = Date() }
    }
}
