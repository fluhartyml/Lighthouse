//
//  CustomNotesEditView.swift
//  Lighthouse
//
//  The specialized create sheet for the "Custom / Notes" template (roadmap
//  008) — the catch-all. Body-forward: Title · a large multiline Note body ·
//  optional PIN/Code · attachments (scan/camera/library + Fill-from-image OCR).
//  Leave PIN/Code blank and it's a plain note; fill it and it holds a coded
//  thing. This is the intentional catch-all sheet a new folder gets when it
//  isn't a specialized type — NOT a generic fallback. Until Journal/Receipts/
//  Appointments have their own sheets, ItemListView routes those here too.
//
//  (Formerly AddItemView; renamed when the folder-specialization pass removed
//  the one-size-fits-all entry sheet.)
//

import SwiftUI
import SwiftData
import PhotosUI
#if canImport(UIKit)
import UIKit
#endif

struct CustomNotesEditView: View {
    let folder: Folder
    @Binding var initialImages: [Data]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var notes = ""
    #if os(iOS)
    /// The note a recording is being made into, once Record has created it.
    @State private var recordingNote: Note?
    #endif
    @State private var attachedImages: [Data] = []
    @State private var hasLoadedInitial = false
    @State private var showScanner = false
    @State private var showCamera = false
    @State private var showScannerMac = false
    @State private var libraryItem: PhotosPickerItem?
    @State private var viewingImage: ViewableImage?
    @State private var isReadingCard = false
    @State private var taggedLat: Double?
    @State private var taggedLon: Double?

    private struct ViewableImage: Identifiable {
        let id = UUID()
        let data: Data
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Title", text: $title)
                        .font(.system(size: 18))
                } header: {
                    Text("Title").font(.system(size: 18))
                }

                // The note body leads — this is the point of a Custom/Notes item.
                Section {
                    TextEditor(text: $notes)
                        .font(.system(size: 18))
                        .frame(minHeight: 220)
                } header: {
                    Text("Note").font(.system(size: 18))
                }

                // PIN / Code used to sit here. Michael took it off the note sheet on
                // 2026-08-20: "remove it from notes because its not needed." A code
                // belongs in Codes / Accounts, which exists for exactly that, and
                // carrying a second way to do it on the generic sheet is the extra
                // concept he keeps taking out of this app. Nothing is lost — a note
                // that already carries a code keeps it in the data and the detail
                // view still surfaces it.

                Section {
                    captureButtons
                    if !attachedImages.isEmpty {
                        fillFromImageButton
                    }
                    imageArea
                } header: {
                    Text("Attachments").font(.system(size: 18))
                } footer: {
                    if !attachedImages.isEmpty {
                        Text("\"Fill from image\" reads the image with on-device text recognition and fills any empty fields — you can edit them before saving.")
                            .font(.system(size: 18))
                    }
                }

                Section {
                    TagLocationControl(latitude: $taggedLat, longitude: $taggedLon,
                                       placeName: title)
                } header: {
                    Text("Location").font(.system(size: 18))
                } footer: {
                    Text("Tag where you made this note — adds a map pin you can open in Maps.")
                        .font(.system(size: 18))
                }
            }
            #if os(iOS)
            .sheet(item: $recordingNote) { note in
                NoteRecorderView(note: note)
            }
            #endif
            #if os(macOS)
            .formStyle(.grouped)
            .frame(minWidth: 480, minHeight: 640)
            #endif
            .resizingNavigationTitle("New Note")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                        .font(.system(size: 18))
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { save() }
                        .font(.system(size: 18, weight: .semibold))
                }
            }
            .onAppear {
                if !hasLoadedInitial {
                    attachedImages = initialImages
                    hasLoadedInitial = true
                }
            }
            .onChange(of: libraryItem) { _, newItem in
                guard let newItem else { return }
                Task {
                    if let data = try? await newItem.loadTransferable(type: Data.self) {
                        attachedImages.append(data)
                    }
                    libraryItem = nil
                }
            }
            #if os(iOS)
            .sheet(isPresented: $showScanner) {
                DocumentScannerView { pages in
                    attachedImages.append(contentsOf: pages)
                }
            }
            .sheet(isPresented: $showCamera) {
                CameraCaptureView { data in
                    attachedImages.append(data)
                }
            }
            .sheet(item: $viewingImage) { viewable in
                ImageViewerView(imageData: viewable.data)
            }
            #else
            .sheet(isPresented: $showScannerMac) {
                ScannerSheet { pages in
                    attachedImages.append(contentsOf: pages)
                }
            }
            #endif
        }
    }

    // MARK: - Capture buttons

    private var captureButtons: some View {
        HStack(spacing: 28) {
            #if os(iOS)
            captureButton("Scan", systemImage: "doc.viewfinder") { showScanner = true }
            captureButton("Camera", systemImage: "camera") { showCamera = true }
            // The fourth answer to "how do I get something into this note?"
            // (Michael, 2026-08-20). Not a new screen concept — a peer of the
            // three beside it.
            captureButton("Transcribe", systemImage: "mic") { startRecording() }
            #else
            captureButton("Scan", systemImage: "scanner") { showScannerMac = true }
            #endif

            PhotosPicker(selection: $libraryItem, matching: .images) {
                captureLabel("Library", systemImage: "photo.on.rectangle")
            }
            .buttonStyle(.plain)

            Spacer()
        }
        .padding(.vertical, 4)
    }

    private func captureButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { captureLabel(title, systemImage: systemImage) }
            .buttonStyle(.plain)
    }

    private func captureLabel(_ title: String, systemImage: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: systemImage).font(.system(size: 24))
            Text(title).font(.system(size: 14))
        }
        .foregroundStyle(Color.accentColor)
    }

    // MARK: - Large image area (below attachments)

    @ViewBuilder
    private var imageArea: some View {
        if attachedImages.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "doc.text.image")
                    .font(.system(size: 40))
                    .foregroundStyle(.secondary)
                Text("Add an image — it'll appear here.")
                    .font(.system(size: 18))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 140)
            .padding(.vertical, 12)
        } else {
            VStack(spacing: 12) {
                ForEach(attachedImages.indices, id: \.self) { index in
                    largeImage(at: index)
                }
            }
            .padding(.vertical, 4)
        }
    }

    @ViewBuilder
    private func largeImage(at index: Int) -> some View {
        #if canImport(UIKit)
        if let uiImage = UIImage(data: attachedImages[index]) {
            Image(uiImage: uiImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(maxHeight: 360)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .onTapGesture { viewingImage = ViewableImage(data: attachedImages[index]) }
                .contextMenu { removeButton(at: index) }
        }
        #else
        if let nsImage = NSImage(data: attachedImages[index]) {
            Image(nsImage: nsImage)
                .resizable()
                .scaledToFit()
                .frame(maxWidth: .infinity)
                .frame(maxHeight: 360)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .contextMenu { removeButton(at: index) }
        }
        #endif
    }

    private func removeButton(at index: Int) -> some View {
        Button(role: .destructive) {
            attachedImages.remove(at: index)
        } label: {
            Label("Remove Image", systemImage: "trash")
        }
    }

    // MARK: - Fill from image (on-device OCR)

    private var fillFromImageButton: some View {
        Button {
            fillFromCard()
        } label: {
            HStack(spacing: 8) {
                if isReadingCard {
                    ProgressView()
                } else {
                    Image(systemName: "text.viewfinder").font(.system(size: 18))
                }
                Text(isReadingCard ? "Reading…" : "Fill from image")
                    .font(.system(size: 18, weight: .semibold))
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .disabled(isReadingCard)
    }

    /// Read the first image with on-device OCR and fill any EMPTY fields — never
    /// overwrites something the user already typed.
    private func fillFromCard() {
        guard let first = attachedImages.first else { return }
        Task {
            isReadingCard = true
            defer { isReadingCard = false }
            guard let card = await CardTextRecognizer.recognize(from: first) else { return }

            // On an Apple-Intelligence device, let the on-device model sort the
            // text into the right fields; otherwise use the plain OCR heuristics.
            if let smart = await CardFieldExtractor.extract(from: card.fullText) {
                if title.isEmpty, !smart.title.isEmpty { title = smart.title }
                if notes.isEmpty, !smart.notes.isEmpty { notes = smart.notes }
            } else {
                if title.isEmpty, let suggested = card.suggestedTitle { title = suggested }
            }
            // Whatever ran, never leave notes blank when text was read.
            if notes.isEmpty { notes = card.fullText }
        }
    }

    // MARK: - Save

    private func save() {
        _ = persist()
        dismiss()
    }

    /// Create the record and hand it back, so Record can bring it into existence
    /// before the recording starts rather than after.
    @discardableResult
    private func persist() -> VaultItem {
        let newItem = VaultItem(
            title: title.isEmpty ? "Untitled" : title,
            notes: notes,
            folder: folder
        )
        newItem.appendPhotos(attachedImages, in: modelContext)
        newItem.locationLatitude = taggedLat
        newItem.locationLongitude = taggedLon
        modelContext.insert(newItem)
        return newItem
    }

    #if os(iOS)
    /// Start a recording from the capture row.
    ///
    /// THE NOTE EXISTS THE MOMENT YOU HIT RECORD — Michael's own idea, from the
    /// day he described how his doctor's visit should have gone. The record and
    /// its note are created FIRST, so the audio has a home from the first second
    /// and the failure he actually hit (a recording with nowhere to land when
    /// transcription died) becomes structurally impossible rather than something
    /// a save step has to catch afterwards.
    private func startRecording() {
        let item = persist()
        let note = item.primaryNote(in: modelContext, creatingIfNeeded: true)
        try? modelContext.save()   // on disk before the recorder opens
        recordingNote = note
    }
    #endif
}

// Lets `Data` drive `.sheet(item:)` — used by ItemDetailView's image viewer.
extension Data: @retroactive Identifiable {
    public var id: Int { hashValue }
}
