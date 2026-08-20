//
//  ExistingContactPickerView.swift
//  Lighthouse
//
//  Put a contact you ALREADY have into another folder, instead of typing a
//  second card for the same person (Michael, 2026-08-19).
//
//  This is the contact half of the pattern the photo library already uses --
//  MasterPhotoPickerView is the model, and the gesture is deliberately the same:
//  you are shown what the vault already holds and you pick, rather than creating
//  a fresh copy. It is also how the app learns two records are the same person,
//  because people have no equivalent of comparing bytes. Two cards reading
//  "Dr. Smith" may be one person or two, and only the user knows which.
//
//  Lighthouse never merges contacts on its own -- duplicates are fixed at the
//  source, in Apple Contacts, which already does that job. This just stops the
//  duplicate being created in the first place.
//

import SwiftUI
import SwiftData

/// NOT CURRENTLY REACHABLE — kept deliberately, not abandoned.
///
/// The "+" in a contacts folder briefly offered New Contact / Add Existing…, and
/// Michael took the menu back out (2026-08-20) so the plus goes straight to a new
/// contact. Two reasons, and the first is a plain bug: this sheet was only ever
/// presented in ItemListView's macOS branch, so on iOS the menu item did nothing
/// at all. The second is the real one — adding an existing contact here RE-HOMES
/// the card rather than letting it live in two folders, and proper multi-folder
/// membership needs the contacts master. When that lands, re-present this sheet
/// and have it add a reference instead of moving the record.
struct ExistingContactPickerView: View {
    /// The folder the chosen contacts are being added to.
    let destination: Folder
    let onAdd: ([VaultItem]) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allItems: [VaultItem]

    @State private var selection: Set<PersistentIdentifier> = []
    @State private var searchText = ""

    /// Every contact in the vault that is not already sitting in this folder,
    /// read alphabetically by the name each card files under.
    private var candidates: [VaultItem] {
        let pool = allItems.filter { item in
            item.folder?.template == .contacts
                && item.folder?.persistentModelID != destination.persistentModelID
        }
        let filtered = searchText.isEmpty ? pool : pool.filter {
            $0.filingName.localizedCaseInsensitiveContains(searchText)
                || $0.secondaryName.localizedCaseInsensitiveContains(searchText)
        }
        return filtered.sorted {
            $0.filingName.localizedCaseInsensitiveCompare($1.filingName) == .orderedAscending
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if candidates.isEmpty {
                    ContentUnavailableView("No Other Contacts",
                        systemImage: "person.crop.circle",
                        description: Text("Every contact you have is already in this folder."))
                } else {
                    List(candidates, id: \.persistentModelID, selection: $selection) { item in
                        row(item)
                    }
                    .searchable(text: $searchText, prompt: "Search contacts")
                }
            }
            .resizingNavigationTitle("Add Existing")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let chosen = candidates.filter { selection.contains($0.persistentModelID) }
                        onAdd(chosen)
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(selection.isEmpty)
                }
            }
        }
    }

    private func row(_ item: VaultItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: selection.contains(item.persistentModelID)
                  ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 22))
                .foregroundStyle(selection.contains(item.persistentModelID)
                                 ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
            VStack(alignment: .leading, spacing: 2) {
                Text(item.filingName)
                    .font(.system(size: 19, weight: .semibold))
                if !item.secondaryName.isEmpty {
                    Text(item.secondaryName)
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }
                // Where it lives now, so it is obvious this is the same card
                // rather than a copy about to be made.
                if let home = item.folder?.name, !home.isEmpty {
                    Label(home, systemImage: "folder")
                        .font(.system(size: 18))
                        .foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            if selection.contains(item.persistentModelID) {
                selection.remove(item.persistentModelID)
            } else {
                selection.insert(item.persistentModelID)
            }
        }
    }
}
