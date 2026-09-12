//
//  SidebarView.swift
//  Lighthouse
//
//  Created by Michael Fluharty on 4/16/26.
//

import SwiftUI
import SwiftData

struct SidebarView: View {
    let folders: [Folder]
    @Binding var selectedFolder: Folder?
    @Binding var showAddFolder: Bool
    @Binding var showAbout: Bool
    @Binding var showSettings: Bool
    @Binding var columnVisibility: NavigationSplitViewVisibility
    @Binding var showResetVaultConfirm: Bool
    /// Opens the master photo library, which is deliberately NOT a row in the
    /// folder list (Michael, 2026-08-19): a person handed an unlocked phone
    /// should not stumble into every photo in the vault. A menu item is not
    /// something you stumble into; a permanent button is.
    @Binding var showPhotoLibrary: Bool
    /// Opens the one-time duplicate sweep over the contacts already in the vault.
    @Binding var showDuplicateReview: Bool
    /// Opens every note in the vault in one list.
    @Binding var showAllNotes: Bool
    /// Opens every dated entry in the vault in one list.
    @Binding var showAllDates: Bool
    /// Chunk 4 — the terminal is a ROOM, and this is the door to it.
    /// Michael, 2026-08-23: *"Sidebar it is I suppose."* The sidebar is the hallway,
    /// so a room should be visible from it. It is deliberately NOT a Folder: in this
    /// app a Folder is a view over records and the terminal owns none, so a folder row
    /// would be a lie about the model. It gets its own section instead.
    @Binding var showTerminal: Bool
    @Environment(\.modelContext) private var modelContext
    @Environment(VaultLock.self) private var vaultLock
    @State private var editingFolder: Folder?
    @State private var folderPendingDelete: Folder?

    var body: some View {
        #if os(iOS)
        // Two-row header: the app name gets its own full-width line up top so it
        // stays readable and never crowds into the toolbar, with the controls
        // (menu · add folder · hide/show pane) on a separate row beneath it. The
        // system navigation bar is hidden because this header replaces it.
        VStack(spacing: 0) {
            titleRow
            controlsRow
            Divider()
            folderList
        }
        .toolbar(.hidden, for: .navigationBar)
        #else
        // macOS window is wide — the standard toolbar doesn't crowd or truncate.
        folderList
            .navigationTitle("Lighthouse")
            .toolbar {
                ToolbarItem(placement: .navigation) { overflowMenu }
                ToolbarItem(placement: .primaryAction) { addFolderButton }
            }
        #endif
    }

    /// How many ENTRIES a folder holds — not attachments. Photos now live in the
    /// master library, so a record folder counts its records, a Photo Journal counts
    /// the photos it references, and the master Photos folder counts the photos it
    /// owns (Michael, 2026-07-11). Pulled out so the type-checker doesn't time out.
    private func folderCount(_ folder: Folder) -> Int {
        switch folder.template {
        case .photos:       return folder.mediaAssets?.count ?? 0   // the master library itself
        case .photoJournal: return folder.journalAssetIDs.count     // referenced entries
        default:            return folder.items?.count ?? 0         // records (attachments are in the master)
        }
    }

    /// The sidebar holds two KINDS of destination — the folders, and the terminal
    /// room — but `ContentView` owns them as two separate pieces of state. This maps
    /// one `List` selection onto both, so nothing in `ContentView` had to change and
    /// the detail pane still only ever has one occupant.
    private var destination: Binding<SidebarDestination?> {
        Binding(
            get: {
                if showTerminal { return .terminal }
                if let selectedFolder { return .folder(selectedFolder) }
                return nil
            },
            set: { newValue in
                switch newValue {
                case .terminal:
                    showTerminal = true
                    selectedFolder = nil
                case .folder(let folder):
                    showTerminal = false
                    selectedFolder = folder
                case nil:
                    showTerminal = false
                    selectedFolder = nil
                }
            }
        )
    }

    private var folderList: some View {
        List(selection: destination) {
            // The room. Kept above the folders and in its own section so it reads as
            // a place you go to on purpose, not a toll on the trip to your contacts.
            //
            // ⚠️ It is a TAGGED ROW, not a Button. A Button inside a List that has a
            // `selection:` binding never fires on iOS — the list's own selection
            // gesture eats the tap first. The first cut of this was a Button and it
            // did nothing at all when tapped (Michael, 2026-08-23). Tagging the row
            // is also what makes it highlight while you are in the room.
            Section {
                Label {
                    HStack {
                        Text("Terminal")
                            .font(.system(size: 18))
                        Spacer()
                    }
                } icon: {
                    Image(systemName: "apple.terminal")
                        .foregroundStyle(.blue)
                }
                .tag(SidebarDestination.terminal)
            }

            // ⭐ THE VAULT, NOW AN EXPLICITLY NAMED SECTION. Michael, 2026-09-01:
            // "please make the sidebar divided in two sections."
            //
            // WHY THE SPLIT IS STRUCTURAL AND NOT DECORATION. Everything in THIS
            // section is a SwiftData `Folder` that syncs through CloudKit. The
            // Health section below is a live shell over HealthKit that persists
            // NOTHING. The divider is the only thing on screen that tells him which
            // records are his and which belong to another app.
            // See Aide/HEALTH-INTEGRATION-MAP.md §7.
            Section("Lighthouse") {
            // The master photo library is a storage layer, not a place you visit.
            // It never appears here; it is reached from the overflow menu, behind
            // its own Face ID prompt.
            ForEach(folders.filter { $0.template != .photos }) { folder in
                Label {
                    HStack {
                        Text(folder.name)
                            .font(.system(size: 18))
                        Spacer()
                        // Lockbox: every folder reflects the single vault state.
                        Image(systemName: vaultLock.isUnlocked ? "lock.open.fill" : "lock.fill")
                            .font(.system(size: 14))
                            .foregroundStyle(vaultLock.isUnlocked ? Color.secondary : Color.blue)
                            .accessibilityLabel(vaultLock.isUnlocked ? "Unlocked" : "Locked")
                        Text("\(folderCount(folder))")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                } icon: {
                    Image(systemName: folder.iconName)
                        .foregroundStyle(.blue)
                }
                .tag(SidebarDestination.folder(folder))
                .draggable(folder.name)
                // Long-press (iOS) / right-click (macOS) to edit or delete a
                // folder. Swipe-to-delete was removed: it was too easy to trigger
                // by accident, and deleting a folder takes everything in it.
                .contextMenu {
                    // The master photo library is the single source of truth for
                    // every photo used anywhere in the app, so it can't be renamed
                    // or deleted (Michael, 2026-07-11). It's also excluded from the
                    // New Folder picker, so there's only ever one.
                    if folder.template == .photos {
                        Label("Master photo library — always here", systemImage: "lock.fill")
                    } else {
                        Button {
                            editingFolder = folder
                        } label: {
                            Label("Edit Folder", systemImage: "pencil")
                        }
                        Button(role: .destructive) {
                            folderPendingDelete = folder
                        } label: {
                            Label("Delete Folder", systemImage: "trash")
                        }
                    }
                }
            }
            }

            // ⭐ THE HEALTH SHELL — the second section, 2026-09-01.
            //
            // ⛔ IT IS DELIBERATELY EMPTY OF STRUCTURE. He asked for the SPLIT and
            // said so plainly when I ran ahead: "you are too far ahead of me on the
            // sidebar i am just in the making it two parts not what the second part
            // is divided up into." What goes in here is HIS next decision, not mine.
            //
            // ⚠️ AND WHEN IT IS FILLED: NOT as an eighth FolderTemplate. A template
            // case would look correct here and quietly put health data into the
            // CloudKit container. His words: "a vault that shells around, encases
            // the health app data" — the resemblance lives in the VIEW layer only.
            Section("Health") {
                Label {
                    Text("Not connected")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                } icon: {
                    Image(systemName: "heart.text.square")
                        .foregroundStyle(.secondary)
                }
                // No .tag() — nothing to navigate to yet, so it must not be
                // selectable. A row that highlights and opens nothing reads as a bug.
                .selectionDisabled()
            }
        }
        .sheet(item: $editingFolder) { folder in
            AddFolderView(folderToEdit: folder)
        }
        .confirmationDialog(
            "Delete “\(folderPendingDelete?.name ?? "")”?",
            isPresented: Binding(
                get: { folderPendingDelete != nil },
                set: { if !$0 { folderPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete Folder", role: .destructive) {
                if let folder = folderPendingDelete { deleteFolder(folder) }
                folderPendingDelete = nil
            }
            Button("Cancel", role: .cancel) { folderPendingDelete = nil }
        } message: {
            Text("This removes the folder and everything in it. This can't be undone.")
        }
    }

    #if os(iOS)
    private var titleRow: some View {
        HStack {
            Text("Lighthouse")
                .font(.title2.weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Spacer()
        }
        .padding(.horizontal)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }

    private var controlsRow: some View {
        HStack(spacing: 20) {
            overflowMenu
            addFolderButton
            Spacer()
            Button {
                withAnimation {
                    columnVisibility = (columnVisibility == .detailOnly) ? .all : .detailOnly
                }
            } label: {
                Image(systemName: "sidebar.left")
            }
            .accessibilityLabel("Hide or show sidebar")
        }
        .font(.title3)
        .padding(.horizontal)
        .padding(.bottom, 8)
    }
    #endif

    private var addFolderButton: some View {
        Button {
            showAddFolder = true
        } label: {
            Label("Add Folder", systemImage: "folder.badge.plus")
        }
    }

    // About + Settings (+ dev reset) in a single menu so the controls row stays
    // compact. Settings is Face-ID gated because it governs vault security.
    private var overflowMenu: some View {
        Menu {
            Button {
                showAbout = true
            } label: {
                Label("About", systemImage: "info.circle")
            }
            // Face ID again, even inside an already-unlocked vault (Michael):
            // this is the surface he most wants protected, so handing someone an
            // unlocked phone still does not expose it.
            Button {
                Task {
                    if await BiometricAuthenticator.authenticate(reason: "Open All Photos") {
                        showPhotoLibrary = true
                    }
                }
            } label: {
                Label("All Photos", systemImage: "photo.on.rectangle.angled")
            }
            Button {
                showAllDates = true
            } label: {
                Label("All Dates", systemImage: "calendar")
            }
            Button {
                showAllNotes = true
            } label: {
                Label("All Notes", systemImage: "note.text")
            }
            Button {
                showDuplicateReview = true
            } label: {
                Label("Find Duplicates", systemImage: "person.2.slash")
            }
            Button {
                Task {
                    if await BiometricAuthenticator.authenticate(reason: "Open Settings") {
                        showSettings = true
                    }
                }
            } label: {
                Label("Settings", systemImage: "gearshape")
            }
#if DEBUG
            Divider()
            Button(role: .destructive) {
                // Defer so the Menu fully dismisses before the alert is triggered —
                // flipping the flag inside the menu's dismissal gets swallowed on iPad.
                DispatchQueue.main.async { showResetVaultConfirm = true }
            } label: {
                Label("Reset Vault", systemImage: "trash")
            }
#endif
        } label: {
            Image(systemName: "ellipsis.circle")
        }
    }

    private func deleteFolder(_ folder: Folder) {
        // Clear the selection first if we're deleting the open folder, so the
        // detail pane doesn't hold a reference to a deleted record.
        if selectedFolder == folder { selectedFolder = nil }
        // The folder's own journal references plus every reference its items
        // hold. Deleting the folder cascades the items; this sweeps up the
        // photos none of them were sharing with anything else.
        let carried = PhotoReferences.assetIDs(carriedBy: folder)
        modelContext.delete(folder)
        PhotoReferences.deleteIfUnreferenced(carried, in: modelContext)
    }
}

/// What the sidebar can be pointed at. A folder is a view over records; the terminal
/// owns none, which is why it is a separate case rather than a fake Folder.
enum SidebarDestination: Hashable {
    case terminal
    case folder(Folder)
}
