//
//  MeetingSummaryView.swift
//  Lighthouse
//
//  What came out of an appointment, captured on the appointment itself
//  (Michael, 2026-08-19). He named it: a MEETING SUMMARY.
//
//  The shape is his, and it is better than what I proposed. I wanted the app to
//  ask "did you attend?" after the fact. He removed the need for the question:
//  the capture surface opens at the START and stays open, you add things AS the
//  meeting happens — notes, scans, a photo of the whiteboard — and you close it
//  by saying you attended. He is the end signal, so the app never guesses a
//  duration and never interrupts while a doctor is still talking.
//
//  Two rules fall out of that:
//    • Writing a summary INFERS attendance. The act of capturing is the signal,
//      so there is no extra tap and no extra control.
//    • You can also mark attended with nothing written — "this page
//      intentionally left blank." Deliberately empty, not accidentally empty.
//  And no summary at all means UNKNOWN, never "cancelled": he may have gone and
//  simply written nothing, and asserting he skipped it would be putting wrong
//  information into a memory aid.
//
//  Photos captured here are references into the master library, like every other
//  photo in the app — reference counting keeps them alive while this meeting
//  points at them.
//

import SwiftUI
import SwiftData
import PhotosUI

struct MeetingSummaryView: View {
    let contactName: String
    @State var value: SignificantDate
    let onSave: (SignificantDate) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allMedia: [MediaAsset]

    @State private var libraryItem: PhotosPickerItem?
    @State private var showCamera = false
    @State private var showScanner = false
    @State private var isCapturing = false

    private var captured: [MediaAsset] {
        let ids = value.summaryAssetIDs
        let byID = Dictionary(allMedia.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return ids.compactMap { byID[$0] }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(value.label.isEmpty ? contactName : "\(value.label) — \(contactName)")
                        .font(.system(size: 19, weight: .semibold))
                    Text(value.date, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }

                Section("What came out of it") {
                    TextEditor(text: $value.summary)
                        .frame(minHeight: 140)
                        .font(.system(size: 18))
                }

                Section("Handouts, scans, whiteboard") {
                    if !captured.isEmpty {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(captured) { asset in
                                    MediaThumbnailImage(data: asset.thumbnailData ?? asset.data)
                                        .frame(width: 90, height: 90)
                                        .clipShape(RoundedRectangle(cornerRadius: 8))
                                }
                            }
                        }
                    }
                    HStack(spacing: 18) {
                        PhotosPicker(selection: $libraryItem, matching: .images) {
                            Label("Library", systemImage: "photo.on.rectangle")
                        }
                        #if os(iOS)
                        Button { showCamera = true } label: { Label("Camera", systemImage: "camera") }
                        Button { showScanner = true } label: { Label("Scan", systemImage: "doc.viewfinder") }
                        #endif
                    }
                    .font(.system(size: 18))
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                }

                Section("Did it happen?") {
                    // Inferred, not asked: capture anything and it reads as attended.
                    // The picker is here for the two cases capture cannot express —
                    // "I went and wrote nothing", and "it was cancelled".
                    Picker("Outcome", selection: $value.attendance) {
                        ForEach(Attendance.allCases) { a in
                            Label(a.displayName, systemImage: a.iconName).tag(a)
                        }
                    }
                    if value.attendance == .unknown && value.hasSummary {
                        Label("Reads as attended — you wrote something.",
                              systemImage: "checkmark.circle.fill")
                            .font(.system(size: 18))
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        // "This page intentionally left blank" — deliberately empty.
                        value.attendance = .attended
                    } label: {
                        Label("I attended, nothing to note", systemImage: "checkmark.seal")
                    }
                    .font(.system(size: 18))
                }
            }
            #if os(macOS)
            .formStyle(.grouped).frame(minWidth: 460, minHeight: 520)
            #endif
            .resizingNavigationTitle("Meeting Summary")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { onSave(value); dismiss() }.fontWeight(.semibold)
                }
            }
            #if os(iOS)
            .fullScreenCover(isPresented: $showCamera) {
                CameraCaptureView { data in store(data) }
            }
            .fullScreenCover(isPresented: $showScanner) {
                DocumentScannerView { pages in pages.forEach { store($0) } }
            }
            #endif
            .onChange(of: libraryItem) { _, newValue in
                guard let newValue else { return }
                Task {
                    if let data = try? await newValue.loadTransferable(type: Data.self) { store(data) }
                    libraryItem = nil
                }
            }
        }
    }

    /// Bytes go once into the master library; the meeting keeps a reference.
    private func store(_ data: Data) {
        let asset = MasterPhotoLibrary.store(data, in: modelContext)
        var ids = value.summaryAssetIDs
        ids.append(asset.id)
        value.summaryAssetIDs = ids
    }
}
