//
//  AllDatesView.swift
//  Lighthouse
//
//  Every dated entry in the vault, in one list (Michael, 2026-08-19). The reason
//  he gave for an appointments master was concrete: he wants to see all his
//  upcoming appointments in ONE place instead of hunting card by card.
//
//  His vet is the case that settled the shape — that contact needs two scheduled
//  things at the same time, a yearly rabies vaccine and a booked visit, and they
//  differ in exactly one way: how they END. A recurring one rolls forward a year.
//  A one-off drops into the interaction log once it passes. So this list splits
//  on time rather than on type: what is still coming, and what has been.
//

import SwiftUI
import SwiftData

struct AllDatesView: View {
    @Environment(\.dismiss) private var dismiss
    @Query private var allItems: [VaultItem]
    @State private var searchText = ""

    private struct Entry: Identifiable {
        let id: UUID
        let date: SignificantDate
        let who: String
        let folder: String
    }

    private var entries: [Entry] {
        var out: [Entry] = []
        for item in allItems {
            let who = item.filingName.isEmpty ? (item.title.isEmpty ? "Untitled" : item.title) : item.filingName
            for d in item.significantDates {
                out.append(Entry(id: d.id, date: d, who: who, folder: item.folder?.name ?? ""))
            }
        }
        guard !searchText.isEmpty else { return out }
        return out.filter {
            $0.who.localizedCaseInsensitiveContains(searchText)
                || $0.date.label.localizedCaseInsensitiveContains(searchText)
                || $0.date.note.localizedCaseInsensitiveContains(searchText)
        }
    }

    /// Still to come — the half he actually asked for. A recurring entry always
    /// counts as upcoming, because it rolls forward rather than expiring.
    private var upcoming: [Entry] {
        entries.filter { $0.date.recurring || $0.date.date >= Date() }
               .sorted { $0.date.date < $1.date.date }
    }

    private var past: [Entry] {
        entries.filter { !$0.date.recurring && $0.date.date < Date() }
               .sorted { $0.date.date > $1.date.date }
    }

    var body: some View {
        NavigationStack {
            Group {
                if entries.isEmpty {
                    ContentUnavailableView("Nothing Scheduled",
                        systemImage: "calendar",
                        description: Text("Appointments and recurring dates you add to a record show up here."))
                } else {
                    List {
                        if !upcoming.isEmpty {
                            Section("Coming up") { ForEach(upcoming) { row($0) } }
                        }
                        if !past.isEmpty {
                            Section("Past") { ForEach(past) { row($0) } }
                        }
                    }
                    .searchable(text: $searchText, prompt: "Search dates")
                }
            }
            .resizingNavigationTitle("All Dates")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
    }

    private func row(_ e: Entry) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Label(e.date.kind.displayName, systemImage: e.date.kind.iconName)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
            if !e.date.label.isEmpty {
                Text(e.date.label).font(.system(size: 18, weight: .semibold))
            }
            HStack(spacing: 6) {
                Text(e.date.date, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                if e.date.recurring { Text("· yearly") }
            }
            .font(.system(size: 16))
            // Whose date this is — the thing you cannot see when they are scattered
            // across contact cards one at a time.
            Text(e.folder.isEmpty ? e.who : "\(e.who) · \(e.folder)")
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
            if !e.date.note.isEmpty {
                Text(e.date.note).font(.system(size: 16)).lineLimit(2)
            }
            if let reminder = e.date.reminderDescription {
                Label(reminder, systemImage: "bell.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.blue)
            }
        }
        .padding(.vertical, 3)
    }
}
