//
//  ItemListView.swift
//  Lighthouse
//
//  Created by Michael Fluharty on 4/16/26.
//

import SwiftUI
import SwiftData
import PhotosUI
import UniformTypeIdentifiers

struct ItemListView: View {
    let folder: Folder
    @Binding var selectedItem: VaultItem?
    @Binding var searchText: String
    @Environment(\.modelContext) private var modelContext
    /// Master library, in memory, so row thumbnails resolve photo references.
    @Query private var allMedia: [MediaAsset]
    @State private var showAddItem = false
    @State private var showAddContact = false
    @State private var showAddCard = false
    @State private var showAddCodes = false
    @State private var showAddJournal = false
    @State private var showAddAppt = false
    @State private var showAddReceipt = false
    @State private var showConfigureFields = false
    @State private var showQuickTags = false
    @State private var exportFile: ExportFile?

    private struct ExportFile: Identifiable {
        let id = UUID()
        let url: URL
    }
    @State private var showScanner = false
    @State private var showPhotoPicker = false
    @State private var scannedPages: [Data] = []
    @State private var selectedPhotos: [PhotosPickerItem] = []
    #if os(macOS)
    @State private var showScannerSheet = false
    #endif

    /// Which slice of a contacts roster is showing. Resets to Both each time the
    /// folder is opened — a filter that silently persists is a filter that hides
    /// records from you without saying so.
    @State private var contactFilter: ContactRosterFilter = .both

    var filteredItems: [VaultItem] {
        // Journal sorts by each entry's OWN date+time (newest first) so editing
        // an old entry never bumps it; every other folder sorts by last-modified.
        let source = folder.items ?? []
        let items: [VaultItem]
        switch folder.template {
        case .journal:
            items = source.sorted { $0.journalDate > $1.journalDate }
        case .contacts:
            // A CRM folder is a roster, so it reads alphabetically — and each card
            // files under whichever name its Person/Business toggle chose. That
            // toggle IS the alphabetising choice (Michael, 2026-08-19); sorting by
            // last-modified made the list unscannable.
            items = source.sorted {
                $0.filingName.localizedCaseInsensitiveCompare($1.filingName) == .orderedAscending
            }
        default:
            items = source.sorted { $0.dateModified > $1.dateModified }
        }
        // Person/Business is the filing key, so it is also how the roster reads
        // two ways (Michael, 2026-08-20). Only contacts folders have the key.
        var shown = items
        if folder.template == .contacts {
            shown = shown.filter { contactFilter.matches($0) }
        }
        if searchText.isEmpty {
            return shown
        }
        return shown.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.notes.localizedCaseInsensitiveContains(searchText)
        }
    }

    // Dispatch by the folder's TEMPLATE, not its name (roadmap 001/002).
    var isContactFolder: Bool { folder.template == .contacts }

    var body: some View {
        List(selection: $selectedItem) {
            ForEach(filteredItems) { item in
                itemRow(item)
                    .tag(item)
            }
            .onDelete(perform: deleteItems)
        }
        .safeAreaInset(edge: .top) {
            if isContactFolder {
                ContactFilterBar(selection: $contactFilter)
            }
        }
        .resizingNavigationTitle(folder.name)
        #if os(macOS)
        // Continuity Camera import removed (CloudKit sync makes the iPhone-camera
        // path redundant on the Mac). USB/network scanning via ScannerSheet stays.
        .sheet(isPresented: $showScannerSheet) {
            ScannerSheet { pages in
                scannedPages = pages
                showAddItem = true
            }
        }
        #endif
        .toolbar {
            // Plus adds a new record, in every folder including contacts.
            //
            // It briefly offered a two-item menu — New Contact / Add Existing… —
            // and Michael took it back out (2026-08-20): "i would remove both
            // options and go directly to add new contact." He is right, and for a
            // better reason than the picker misbehaving. Add Existing only lists
            // contacts sitting in OTHER contacts folders, so on a vault with one
            // such folder it always comes up empty; and it re-homes a card rather
            // than letting it live in two folders, which is what it would actually
            // need to do. So it was charging every new-contact tap an extra step to
            // offer something that cannot help until the contacts master lands.
            // ExistingContactPickerView is kept, unreferenced, for that day.
            ToolbarItem(placement: .primaryAction) {
                Button { addTapped() } label: { Label("Add Item", systemImage: "plus") }
            }
            // Per-folder menu: Configure Fields (005a/b) for every item folder,
            // plus Journal export (roadmap 009 + Michael 7/6).
            if folder.template != .photos {
                ToolbarItem(placement: .automatic) {
                    Menu {
                        Button { showConfigureFields = true } label: {
                            Label("Configure Fields", systemImage: "slider.horizontal.3")
                        }
                        // Contacts only: the app-wide interaction Quick tags, a peer
                        // of Configure Fields (they're interaction config, not a field).
                        if folder.template == .contacts {
                            Button { showQuickTags = true } label: {
                                Label("Quick tags", systemImage: "tag")
                            }
                        }
                        if folder.template == .journal {
                            Divider()
                            Button { exportJournal(asPDF: false) } label: {
                                Label("Export Markdown (.zip)", systemImage: "doc.plaintext")
                            }
                            Button { exportJournal(asPDF: true) } label: {
                                Label("Export PDF", systemImage: "doc.richtext")
                            }
                            // ENEX — parallel, droppable module (Apple Notes import).
                            Button { exportENEX() } label: {
                                Label("Export Evernote (.enex)", systemImage: "note.text")
                            }
                        }
                    } label: {
                        Label("Folder options", systemImage: "ellipsis.circle")
                    }
                }
            }
            #if os(macOS)
            ToolbarItem(placement: .automatic) {
                Button { showScannerSheet = true } label: { Label("Scan", systemImage: "scanner") }
            }
            #endif
        }
        .sheet(isPresented: $showConfigureFields) {
            ConfigureFieldsView(folder: folder)
        }
        .sheet(isPresented: $showQuickTags) {
            NavigationStack {
                QuickTagsEditorView()
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Done") { showQuickTags = false }
                        }
                    }
            }
        }
        #if os(iOS)
        .fullScreenCover(isPresented: $showAddItem) {
            CustomNotesEditView(folder: folder, initialImages: $scannedPages)
                .holdsVaultActivity()
                .onDisappear {
                    scannedPages = []
                }
        }
        #else
        .sheet(isPresented: $showAddItem) {
            CustomNotesEditView(folder: folder, initialImages: $scannedPages)
                .holdsVaultActivity()
                .onDisappear {
                    scannedPages = []
                }
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: $showAddContact) {
            ContactEditView(folder: folder)
        }
        #else
        .sheet(isPresented: $showAddContact) {
            ContactEditView(folder: folder)
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: $showAddCard) {
            CardEditView(folder: folder)
                .holdsVaultActivity()
        }
        #else
        .sheet(isPresented: $showAddCard) {
            CardEditView(folder: folder)
                .holdsVaultActivity()
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: $showAddCodes) {
            CodesAccountsEditView(folder: folder)
                .holdsVaultActivity()
        }
        #else
        .sheet(isPresented: $showAddCodes) {
            CodesAccountsEditView(folder: folder)
                .holdsVaultActivity()
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: $showAddJournal) {
            JournalEntryEditView(folder: folder)
                .holdsVaultActivity()
        }
        #else
        .sheet(isPresented: $showAddJournal) {
            JournalEntryEditView(folder: folder)
                .holdsVaultActivity()
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: $showAddAppt) {
            AppointmentEditView(folder: folder)
                .holdsVaultActivity()
        }
        #else
        .sheet(isPresented: $showAddAppt) {
            AppointmentEditView(folder: folder)
                .holdsVaultActivity()
        }
        #endif
        #if os(iOS)
        .fullScreenCover(isPresented: $showAddReceipt) {
            ReceiptEditView(folder: folder)
                .holdsVaultActivity()
        }
        #else
        .sheet(isPresented: $showAddReceipt) {
            ReceiptEditView(folder: folder)
                .holdsVaultActivity()
        }
        #endif
        #if os(iOS)
        .sheet(item: $exportFile) { file in
            FileShareSheet(urls: [file.url])
        }
        #endif
        #if os(iOS)
        .sheet(isPresented: $showScanner, onDismiss: {
            if !scannedPages.isEmpty {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    showAddItem = true
                }
            }
        }) {
            DocumentScannerView { pages in
                scannedPages = pages
            }
        }
        #endif
        .photosPicker(isPresented: $showPhotoPicker, selection: $selectedPhotos, matching: .images)
        .onChange(of: selectedPhotos) { _, newPhotos in
            Task {
                var images: [Data] = []
                for photo in newPhotos {
                    if let data = try? await photo.loadTransferable(type: Data.self) {
                        images.append(data)
                    }
                }
                if !images.isEmpty {
                    scannedPages = images
                    selectedPhotos = []
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                        showAddItem = true
                    }
                }
            }
        }
        .dropDestination(for: String.self) { droppedStrings, _ in
            for text in droppedStrings {
                let newItem = VaultItem(title: text, folder: folder)
                modelContext.insert(newItem)
            }
            return true
        }
    }

    private func addTapped() {
        // Route the "+" by folder template — each folder gets its own specialized
        // sheet, never a shared generic one. Contacts/Cards/Codes have theirs;
        // Custom/Notes uses CustomNotesEditView (the catch-all). Journal/Receipts/
        // Appointments fall through to that catch-all only until their own sheets
        // are built. Photos never reaches here (ContentView routes it to the media
        // library), handled for completeness.
        switch folder.template {
        case .contacts:      showAddContact = true
        case .cards:         showAddCard = true
        case .codesAccounts: showAddCodes = true
        case .journal:       showAddJournal = true
        case .appointments:  showAddAppt = true
        case .receipts:      showAddReceipt = true
        case .photos:        showPhotoPicker = true
        case .photoJournal:  break   // routed to PhotoJournalView by ContentView; never reaches here
        case .customNotes:   showAddItem = true
        }
    }

    // MARK: - Journal export (roadmap 009 + Michael 7/6)

    private var journalEntries: [JournalExporter.Entry] {
        filteredItems.map {
            JournalExporter.Entry(date: $0.journalDate, title: $0.title,
                                  body: $0.notes, images: $0.photoData(resolvedFrom: allMedia))
        }
    }

    private func exportJournal(asPDF: Bool) {
        let url = asPDF
            ? JournalExporter.pdf(folderName: folder.name, entries: journalEntries)
            : JournalExporter.markdownArchive(folderName: folder.name, entries: journalEntries)
        deliverExport(url)
    }

    /// Evernote .enex export (parallel, droppable — see ENEXExporter).
    private func exportENEX() {
        deliverExport(ENEXExporter.export(folderName: folder.name, entries: journalEntries))
    }

    private func deliverExport(_ url: URL?) {
        guard let url else { return }
        #if os(iOS)
        exportFile = ExportFile(url: url)
        #else
        NSWorkspace.shared.activateFileViewerSelecting([url])
        #endif
    }

    @ViewBuilder
    private func itemRow(_ item: VaultItem) -> some View {
        let photos = item.photoData(resolvedFrom: allMedia)
        HStack(spacing: 12) {
            // Show first image thumbnail if available
            #if canImport(UIKit)
            if let firstImage = photos.first,
               let uiImage = UIImage(data: firstImage) {
                Image(uiImage: uiImage)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 50, height: 50)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
            }
            #endif

            VStack(alignment: .leading, spacing: 4) {
                // A contact leads with the name it FILES under; the other name
                // sits beneath as context (Urology over Roberts Wilmer, or a
                // friend's name over "target"). Everything else just shows title.
                Text(folder.template == .contacts ? item.filingName : item.title)
                    .font(.system(size: 20, weight: .semibold))
                if folder.template == .contacts, !item.secondaryName.isEmpty {
                    Text(item.secondaryName)
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 8) {
                    if !photos.isEmpty {
                        Label("\(photos.count)", systemImage: "doc.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    }
                    // Journal rows read as YYYY MMM DD HH:MM:SS by the entry's own
                    // date; other folders show the last-modified day.
                    if folder.template == .journal {
                        Text(JournalExporter.label(for: item.journalDate, title: ""))
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    } else {
                        Text(item.dateModified, format: .dateTime.month(.abbreviated).day().year())
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .draggable(item.title) {
            Label(item.title, systemImage: "doc.fill")
                .padding(8)
                .background(.regularMaterial)
                .clipShape(RoundedRectangle(cornerRadius: 8))
        }
    }

    private func deleteItems(at offsets: IndexSet) {
        let items = filteredItems
        // Gather the photo references BEFORE the records go, then sweep up any
        // photo that just lost its last holder. A photo still used elsewhere is
        // untouched — that is the whole point of counting (see PhotoReferences).
        var carried: [UUID] = []
        for index in offsets {
            carried.append(contentsOf: PhotoReferences.assetIDs(carriedBy: items[index]))
            modelContext.delete(items[index])
        }
        PhotoReferences.deleteIfUnreferenced(carried, in: modelContext)
    }
}
