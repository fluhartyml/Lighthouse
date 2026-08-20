//
//  AllNotesView.swift
//  Lighthouse
//
//  Every note in the vault, in one list (Michael, 2026-08-19): "so it can list
//  all notes so you dont have to go within every record unless the user wanted."
//
//  The case for it came out of his own vault. On 17 August he wrote a note
//  recording why he was going to the doctor — and today that note is findable
//  ONLY by opening that contact and scrolling down to Interactions. For a memory
//  aid that is the wrong shape: the one place a thought is guaranteed to be lost
//  is inside a record you have to remember to open.
//
//  Notes live in two different shapes today, which is exactly the problem:
//    • a note RECORD — a VaultItem with a title and body, in a Notes folder
//    • a note FIELD  — free text typed onto a logged Interaction on a contact
//  This list gathers both and says where each one came from, so nothing is
//  hidden inside something else.
//
//  STAGE 1 of the notes work. Michael also locked that the interaction note
//  field should BECOME a note record, so a note lives once and is referenced
//  from wherever it appears. That is a schema change to a live vault and is
//  deliberately not being done unattended — see the commit message.
//

import SwiftUI
import SwiftData

struct AllNotesView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var allItems: [VaultItem]
    @State private var searchText = ""

    /// One row of the list, whatever shape the note is stored in.
    private struct Entry: Identifiable {
        let id: String
        let body: String
        let date: Date
        /// Where this note came from — a record's own notes, or an interaction
        /// logged on a contact. Shown on every row so the list is navigable
        /// rather than a soup of loose text.
        let origin: String
        let originIcon: String
    }

    private var entries: [Entry] {
        var out: [Entry] = []
        for item in allItems {
            let home = item.folder?.name ?? "Vault"
            let who = item.filingName.isEmpty ? (item.title.isEmpty ? "Untitled" : item.title) : item.filingName

            let ownNotes = item.notes.trimmingCharacters(in: .whitespacesAndNewlines)
            if !ownNotes.isEmpty {
                out.append(Entry(id: "item-\(item.persistentModelID)",
                                 body: ownNotes,
                                 date: item.dateModified,
                                 origin: "\(who) · \(home)",
                                 originIcon: item.folder?.iconName ?? "note.text"))
            }
            // The notes buried inside logged interactions — the ones you would
            // otherwise have to open a contact and scroll to find.
            for logged in item.interactions {
                let text = logged.note.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                out.append(Entry(id: "log-\(logged.id)",
                                 body: text,
                                 date: logged.date,
                                 origin: "\(who) · logged \(logged.label ?? logged.type)",
                                 originIcon: logged.iconName ?? "bubble.left"))
            }
            // And the ones attached to a dated entry.
            for dated in item.significantDates {
                let text = dated.note.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty else { continue }
                out.append(Entry(id: "date-\(dated.id)",
                                 body: text,
                                 date: dated.date,
                                 origin: "\(who) · \(dated.kind.displayName)",
                                 originIcon: dated.kind.iconName))
            }
        }
        let filtered = searchText.isEmpty ? out : out.filter {
            $0.body.localizedCaseInsensitiveContains(searchText)
                || $0.origin.localizedCaseInsensitiveContains(searchText)
        }
        return filtered.sorted { $0.date > $1.date }
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView("No Notes Yet",
                        systemImage: "note.text",
                        description: Text("Anything you write — on a record, a logged interaction, or a date — shows up here."))
                } else {
                    List(entries) { entry in
                        VStack(alignment: .leading, spacing: 4) {
                            Text(entry.body)
                                .font(.system(size: 18))
                                .lineLimit(4)
                            HStack(spacing: 6) {
                                Image(systemName: entry.originIcon)
                                Text(entry.origin)
                                Text("·")
                                Text(entry.date, format: .dateTime.month(.abbreviated).day().year())
                            }
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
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
        }
    }
}
