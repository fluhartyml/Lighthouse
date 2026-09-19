//
//  ContentView.swift
//  Lighthouse
//
//  Created by Michael Fluharty on 4/16/26.
//

import SwiftUI
import SwiftData

struct ContentView: View {
    var body: some View {
        VaultTabView()
    }
}

struct VaultTabView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(VaultLock.self) private var vaultLock
    @AppStorage("autoLockMinutes") private var autoLockMinutes = 5
    @Query(sort: \Folder.sortOrder) private var folders: [Folder]
    @State private var selectedFolder: Folder?
    @State private var selectedItem: VaultItem?
    /// Where the user was standing when the vault locked, so unlocking can put
    /// them back. Stored as persistent IDs rather than the objects themselves, so
    /// a record deleted while locked resolves to nil instead of a stale reference.
    @State private var placeBeforeLock: (folder: PersistentIdentifier?, item: PersistentIdentifier?) = (nil, nil)
    @State private var showAddFolder = false
    @State private var showAbout = false
    @State private var showSettings = false
    @State private var showAsk = false
    @State private var searchText = ""
    /// Which slice of a contacts roster is showing. It lives HERE, not in
    /// ItemListView, because the ‹ › navigation is built at this level: state two
    /// views must agree on cannot be owned by one of them. That is the whole cause
    /// of the bug Michael found on 2026-08-21 — › walked past the filter because
    /// the code doing the walking could not see it.
    ///
    /// Resets to Both when the folder changes: a filter that silently persists is a
    /// filter that hides records from you without saying so (his rule, 2026-08-20).
    @State private var contactFilter: ContactRosterFilter = .both
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    // The reset button + dialog are DEBUG-gated; the state is always declared so
    // SidebarView's binding stays valid in release builds.
    @State private var showResetVaultConfirm = false
    @State private var showPhotoLibrary = false
    @State private var showDuplicateReview = false
    @State private var showAllNotes = false
    @State private var showAllDates = false
    /// Chunk 4 — is the terminal room the current destination? Selecting a folder
    /// clears it, and entering the room clears the folder selection, so the detail
    /// pane always has exactly one occupant.
    @State private var showTerminal = false

    var body: some View {
        // Two-column split: folders sidebar + a content column that pushes the
        // item detail within its own NavigationStack (instead of a third column).
        // A 2-column split expands on a Max-class phone in landscape, so the
        // folders sidebar now shows on the phone — not just on iPad/Mac. (A
        // 3-column split only expanded at iPad width, collapsing on every phone.)
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                folders: folders,
                selectedFolder: $selectedFolder,
                showAddFolder: $showAddFolder,
                showAbout: $showAbout,
                showSettings: $showSettings,
                columnVisibility: $columnVisibility,
                showResetVaultConfirm: $showResetVaultConfirm,
                showPhotoLibrary: $showPhotoLibrary,
                showDuplicateReview: $showDuplicateReview,
                showAllNotes: $showAllNotes,
                showAllDates: $showAllDates,
                showTerminal: $showTerminal
            )
            // Give the folders column enough width that names like "Photos"/"Notes"
            // don't truncate.
            .navigationSplitViewColumnWidth(min: 240, ideal: 280)
        } detail: {
            // The room occupies the detail pane rather than a sheet, which is what
            // makes it a room and not a utility popup.
            // ⛔ THE TERMINAL ROOM IS EMPTY ON PURPOSE, 2026-09-12. His decision:
            // "instead of doing the dumb terminal on shell citadel, we can add it in
            // the lighthouse. so we can play around with it and not mess with shell
            // citadel till it works." The old SSH terminal and its whole stack were
            // removed to clear the bench; the dumb terminal goes in here.
            if showTerminal {
                // Built 2026-09-13. A real PTY over SSH attached to the Mac's tmux
                // session — his spec: "i dont want you to fake it i want it to be a
                // 100% terminal connection."
                NavigationStack { TerminalRoomView() }
            } else {
            NavigationStack {
                Group {
                    if usesSideBySideContacts {
                        contactsSplit
                    } else {
                        folderContent
                            // The bar belongs over the roster wherever the card is
                            // NOT beside it — iPhone, and any non-contacts folder
                            // renders nothing here.
                            .safeAreaInset(edge: .top) {
                                if selectedFolder?.template == .contacts, vaultLock.isUnlocked {
                                    contactsBar
                                }
                            }
                    }
                }
                    // Selecting an item in ItemListView sets selectedItem, which
                    // pushes its detail here. Popping clears the binding. The
                    // detail is a pager so you can swipe left/right (iOS) or use
                    // prev/next (macOS) between the folder's records without
                    // popping back to the list. Siblings are snapshotted in the
                    // list's own order at push time.
                    .navigationDestination(item: pushedItem) { item in
                        RecordPagerView(items: orderedSiblings(of: item), current: item)
                    }
                    .searchable(text: $searchText, prompt: "Search vault")
                    .toolbar {
                        // Natural-language recall over the vault. Only offered
                        // while unlocked, since it reads across every entry.
                        if vaultLock.isUnlocked {
                            ToolbarItem(placement: .primaryAction) {
                                Button {
                                    showAsk = true
                                } label: {
                                    Label("Ask", systemImage: "sparkle.magnifyingglass")
                                }
                            }
                        }
                    }
            }
            }
        }
        .onChange(of: selectedFolder) { _, _ in contactFilter = .both }
        // Picking a folder leaves the room. One occupant, always.
        .onChange(of: selectedFolder) { _, newFolder in
            if newFolder != nil { showTerminal = false }
        }
        .sheet(isPresented: $showAsk) {
            AskVaultView { item in
                // Jump to the tapped source entry.
                selectedFolder = item.folder
                selectedItem = item
            }
        }
        .sheet(isPresented: $showAllDates) { AllDatesView() }
        .sheet(isPresented: $showAllNotes) { AllNotesView() }
        .sheet(isPresented: $showDuplicateReview) { DuplicateReviewView() }
        .sheet(isPresented: $showPhotoLibrary) {
            // The master library, reached only from the "..." menu and only after
            // Face ID. Everything else about it is unchanged.
            NavigationStack {
                MediaLibraryView(folder: MasterPhotoLibrary.master(in: modelContext))
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showPhotoLibrary = false }
                        }
                    }
            }
        }
        .sheet(isPresented: $showAddFolder) {
            AddFolderView()
        }
        .sheet(isPresented: $showAbout) {
            AboutView()
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
        }
#if DEBUG
        // An .alert (not .confirmationDialog) so it presents reliably on iPad even
        // when triggered from the sidebar's overflow Menu. The destructive action
        // is additionally gated behind a Face ID / Touch ID challenge — a wipe of
        // the whole vault must never run on a single stray tap.
        .alert(
            "Reset the entire vault?",
            isPresented: $showResetVaultConfirm
        ) {
            Button("Wipe & Reseed", role: .destructive) {
                Task {
                    let ok = await BiometricAuthenticator.authenticate(
                        reason: "Confirm your identity to wipe and reseed the entire vault."
                    )
                    guard ok else { return }
                    selectedItem = nil
                    selectedFolder = nil
                    DefaultFolderSeeder.shared.devResetAndReseed(container: modelContext.container)
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("DEV ONLY: deletes every folder, item, and photo — including the seed-once marker in iCloud — then recreates the starter folders, reproducing a genuine first install. You'll be asked to confirm with Face ID / Touch ID.")
        }
#endif
        // Switching folders drops any pushed item detail so we don't linger on an
        // item that belongs to the folder we just left — but ONLY if it does. An
        // item that lives in the folder being selected is exactly what we want to
        // keep, which is what lets an unlock restore a folder AND the card inside
        // it without this handler racing in and clearing the card.
        .onChange(of: selectedFolder) { _, newFolder in
            if selectedItem?.folder?.persistentModelID != newFolder?.persistentModelID {
                selectedItem = nil
            }
        }
        // Changing the auto-lock timeout in Settings re-arms the running window
        // so the new value takes effect immediately (not just on the next unlock).
        .onChange(of: autoLockMinutes) { _, newValue in
            vaultLock.reschedule(forMinutes: newValue)
        }
        // Locking clears the screen so nothing sensitive sits behind the lock
        // screen. Unlocking puts the user back exactly where they were.
        //
        // Only the first half existed until 2026-08-20, and Michael hit the
        // consequence: the vault timed out while he was reading a contact, Face ID
        // challenged, and he landed on the folder list having lost his place. In a
        // memory aid that is the wrong direction — remembering where you were is
        // the entire product. Clearing on lock is still right; it just was never
        // paired with restoring on unlock. Nothing is weakened: the place is only
        // restored AFTER a successful authentication.
        .onChange(of: vaultLock.isUnlocked) { _, unlocked in
            if !unlocked {
                placeBeforeLock = (selectedFolder?.persistentModelID, selectedItem?.persistentModelID)
                selectedFolder = nil
                selectedItem = nil
            } else {
                if let id = placeBeforeLock.folder { selectedFolder = modelContext.model(for: id) as? Folder }
                if let id = placeBeforeLock.item { selectedItem = modelContext.model(for: id) as? VaultItem }
                placeBeforeLock = (nil, nil)
            }
        }
        // Re-lock protected folders whenever the app leaves the foreground.
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                vaultLock.lockNow()
            }
            // Shares made from Mail, Messages or anywhere else while Lighthouse was
            // away land in the Notes folder as it comes back (SharedInbox.swift).
            if phase == .active {
                SharedInbox.importPending(into: modelContext)
            }
        }
        // And on first launch, which never passes through .active as a change.
        .task { SharedInbox.importPending(into: modelContext) }
        // Starter folders are seeded by DefaultFolderSeeder (called from the app
        // entry point) once CloudKit's initial import has settled — not here,
        // where the store is momentarily empty before the cloud import lands.
    }

    // The content column: the selected folder's contents, or a placeholder.
    // Lives inside the detail NavigationStack so item detail pushes over it.
    @ViewBuilder
    private var folderContent: some View {
        if let folder = selectedFolder {
            // Lockbox: every folder is gated behind the vault lock.
            if !vaultLock.isUnlocked {
                LockedFolderView(folder: folder) {
                    vaultLock.unlock(forMinutes: autoLockMinutes)
                }
            } else if folder.template == .photos {
                MediaLibraryView(folder: folder)
            } else if folder.template == .photoJournal {
                PhotoJournalView(folder: folder)
            } else {
                ItemListView(
                    folder: folder,
                    selectedItem: $selectedItem,
                    searchText: $searchText,
                    contactFilter: $contactFilter
                )
            }
        } else {
            ContentUnavailableView {
                Label {
                    Text("Select a Folder")
                } icon: {
                    Image("BrandMark")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 96, height: 96)
                }
            } description: {
                Text("Choose a folder from the sidebar")
            }
            .font(.system(size: 18))
        }
    }

    /// The item's folder-mates, in the SAME list the roster is showing — filter,
    /// search and sort included. It now calls the one function the roster calls.
    ///
    /// It used to build its own list, and the two drifted: it applied NO filter
    /// (its own comment said "paging walks the whole folder") and it sorted
    /// contacts by dateModified while the roster sorts them alphabetically. So the
    /// arrows visited the wrong records, in the wrong order, and the doc comment
    /// claimed otherwise.
    private func orderedSiblings(of item: VaultItem) -> [VaultItem] {
        guard let folder = item.folder else { return [item] }
        let list = RosterOrder.items(in: folder,
                                     contactFilter: contactFilter,
                                     searchText: searchText)
        // If the current record is filtered out (it was open when the filter
        // changed), keep it reachable rather than paging from nowhere.
        return list.contains(where: { $0.id == item.id }) ? list : [item]
    }

    // MARK: - Contacts side-by-side (macOS)

    /// macOS + a contacts folder = Michael's nested-sidebar layout: the bar spans
    /// the top, the roster stays put on the left, the card sits beside it. Every
    /// other folder keeps the push-over-the-list behaviour it has always had, and
    /// iPhone is untouched — roster and card still swap there, paged by swipe.
    private var usesSideBySideContacts: Bool {
        #if os(macOS)
        return selectedFolder?.template == .contacts && vaultLock.isUnlocked
        #else
        return false
        #endif
    }

    /// Nothing is pushed while the card is already on screen beside the roster.
    private var pushedItem: Binding<VaultItem?> {
        Binding(get: { usesSideBySideContacts ? nil : selectedItem },
                set: { selectedItem = $0 })
    }

    private var visibleRoster: [VaultItem] {
        guard let folder = selectedFolder else { return [] }
        return RosterOrder.items(in: folder,
                                 contactFilter: contactFilter,
                                 searchText: searchText)
    }

    private func canStepContact(_ d: Int) -> Bool {
        guard let current = selectedItem,
              let i = visibleRoster.firstIndex(where: { $0.id == current.id })
        else { return false }
        return visibleRoster.indices.contains(i + d)
    }

    private func stepContact(_ d: Int) {
        guard let current = selectedItem,
              let i = visibleRoster.firstIndex(where: { $0.id == current.id }),
              visibleRoster.indices.contains(i + d)
        else { return }
        selectedItem = visibleRoster[i + d]
    }

    /// The bar — filter always, arrows only where they belong (macOS).
    @ViewBuilder private var contactsBar: some View {
        #if os(macOS)
        ContactFilterBar(selection: $contactFilter,
                         onPrevious: { stepContact(-1) },
                         onNext: { stepContact(1) },
                         canGoPrevious: canStepContact(-1),
                         canGoNext: canStepContact(1))
        #else
        ContactFilterBar(selection: $contactFilter)
        #endif
    }

    @ViewBuilder private var contactsSplit: some View {
        #if os(macOS)
        // The bar is a SAFE AREA INSET, not a layer stacked on top.
        //
        // It was a VStack first, and Michael caught what that did: the roster's first
        // row and the top of the card's photo showed through it, half-faded — both
        // panes scroll, and a bar sitting ON them just frosts whatever slides
        // underneath. As an inset, each pane treats the bar as an edge to stay clear
        // of, so nothing hides beneath it.
        //
        // (He also notes the same frosted-over-content problem was an iOS 27 Messages
        // bug Apple fixed in beta 5 — so the Liquid Glass scroll-edge treatment is
        // sharp-edged in general, not only in my stacking. More reason to let the
        // system handle the edge rather than hand-stack a material over a scroll view.)
        // The inset goes on EACH PANE, not on the split.
        //
        // First attempt stacked the bar in a VStack and it frosted both panes. Second
        // attempt put one .safeAreaInset on the HSplitView — which fixed the roster
        // and did nothing for the card, because the card's own ScrollView lives a
        // level deeper and never saw the split's safe area. Michael's screenshot: the
        // contact's name sliced in half behind the bar while the list beside it sat
        // clean. Each pane owns its own scrolling, so each pane gets its own inset.
        //
        // The bar is drawn ONCE, over the leading pane, and the trailing pane is held
        // clear with matching space — two visible bars would be worse than the bug.
        HSplitView {
            folderContent
                .frame(minWidth: 260, idealWidth: 320, maxWidth: 480)
                .safeAreaInset(edge: .top, spacing: 0) { contactsBar }
            contactCardPane
                .frame(minWidth: 380, maxWidth: .infinity)
                .safeAreaInset(edge: .top, spacing: 0) {
                    contactsBar.opacity(0).accessibilityHidden(true)
                }
        }
        #else
        EmptyView()
        #endif
    }

    @ViewBuilder private var contactCardPane: some View {
        if let item = selectedItem {
            // The filter travels with the card: it decides which of a contact's two
            // names leads. Honest here because the bar is directly above this pane.
            ItemDetailView(item: item,
                           rosterFilter: contactFilter,
                           onDeleted: { selectedItem = nil }) { folder in
                selectedFolder = folder
            }
        } else {
            ContentUnavailableView("Select a Contact",
                                   systemImage: "person.crop.circle",
                                   description: Text("Choose someone from the list"))
        }
    }
}

// MARK: - Record pager (swipe between records)

/// Pages through a folder's records — swipe left/right on iOS, prev/next arrows
/// on macOS — starting at the tapped record. Pushed into the detail
/// NavigationStack, so each ItemDetailView supplies its own title and toolbar;
/// this only adds the paging (and the macOS arrows). Mirrors MediaPagerView.
/// (Michael, 2026-07-11)
struct RecordPagerView: View {
    let items: [VaultItem]
    // VaultItem is a SwiftData @Model, so its identity is a PersistentIdentifier
    // (not a UUID like MediaAsset) — that's what tags/selects the paged records.
    @State private var selection: PersistentIdentifier
    @Environment(\.dismiss) private var dismiss

    init(items: [VaultItem], current: VaultItem) {
        self.items = items.isEmpty ? [current] : items
        _selection = State(initialValue: current.id)
    }

    /// The list this pager sits over — used to label the back button.
    private var backTitle: String { items.first?.folder?.name ?? "Back" }

    var body: some View {
        content
        #if os(iOS)
            // A paged TabView and the NavigationStack's edge-swipe-back both claim
            // a rightward swipe, so swiping to the PREVIOUS record popped to the
            // list instead. Hiding the system back button disables that swipe-pop,
            // freeing right-swipe to page back; an explicit button returns to the
            // list (mirrors how a full-screen photo pager works).
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { dismiss() } label: {
                        // .titleAndIcon, not a bare Label. A toolbar Label collapses
                        // to icon-only when space is tight, and on 2026-08-21 that is
                        // exactly what shipped: a plain "‹" in the same place the Mac
                        // puts its PREVIOUS-record chevron. Michael pressed it
                        // expecting the previous contact and landed back in the folder
                        // list — "i was still thinking mac desktop app with the < >".
                        //
                        // Two different chevrons in the same corner meaning opposite
                        // things is the defect; the swipe was never the problem. A
                        // named button reads as "back to Contacts" instead of
                        // "previous", which is also plain iOS convention.
                        Label(backTitle, systemImage: "chevron.backward")
                            .labelStyle(.titleAndIcon)
                    }
                }
            }
        #endif
        // The macOS prev/next arrows used to live here, in the pager's own toolbar.
        // They moved onto ContactFilterBar (2026-08-21) so they sit with the filter
        // and read the same state — apart, they could not see it, and › paged
        // straight past an active filter. A contacts folder on macOS no longer
        // pushes this pager at all; the card sits beside the roster.
    }

    @ViewBuilder
    private var content: some View {
        #if os(iOS)
        TabView(selection: $selection) {
            ForEach(items) { item in
                ItemDetailView(item: item).tag(item.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        #else
        if let item = items.first(where: { $0.id == selection }) {
            ItemDetailView(item: item)
        } else {
            ContentUnavailableView("Record Unavailable", systemImage: "doc")
        }
        #endif
    }

    #if os(macOS)
    private var currentIndex: Int? { items.firstIndex { $0.id == selection } }
    private func canStep(_ d: Int) -> Bool {
        guard let i = currentIndex else { return false }
        return items.indices.contains(i + d)
    }
    private func step(_ d: Int) {
        guard let i = currentIndex, items.indices.contains(i + d) else { return }
        selection = items[i + d].id
    }
    #endif
}
