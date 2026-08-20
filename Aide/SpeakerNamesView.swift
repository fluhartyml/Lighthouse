//
//  SpeakerNamesView.swift
//  Lighthouse
//
//  Rename the voices in a transcript.
//
//  THIS SCREEN IS WHY DIARIZATION SHIPPED AT ALL. The spike on 2026-08-19
//  over-split Michael's doctor into a third voice, and I read that as a reason to
//  leave the feature out. He corrected it: "the third person split was an annoyance
//  that could have easily been corrected by the user, not a disqualifier for at
//  least trying."
//
//  So the design changed rather than just the decision. The app labels voices
//  "Speaker 1", "Speaker 2" — deliberately generic, because it is GUESSING and a
//  guess should never put a name on a person. Then he renames them, and if the
//  doctor got split in two he gives both halves the same name and they read as one
//  person throughout. The clustering does not have to be right; it has to be
//  correctable.
//
//  Same arrangement as the rest of the app: it proposes, he decides.
//

import SwiftUI
import SwiftData

struct SpeakerNamesView: View {
    @Bindable var note: Note

    @Environment(\.dismiss) private var dismiss
    @State private var names: [String: String] = [:]

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    ForEach(note.detectedSpeakers, id: \.self) { generic in
                        HStack(spacing: 12) {
                            Text(generic)
                                .font(.system(size: 18))
                                .foregroundStyle(.secondary)
                                .frame(width: 96, alignment: .leading)
                            TextField("Name", text: Binding(
                                get: { names[generic] ?? "" },
                                set: { names[generic] = $0 }
                            ))
                            .font(.system(size: 18))
                        }
                    }
                } header: {
                    Text("Who was speaking").font(.system(size: 18))
                } footer: {
                    Text("If one person was split into two voices, give both the same name and they will read as one person.")
                        .font(.system(size: 18))
                }
            }
            #if os(macOS)
            .formStyle(.grouped)
            .frame(minWidth: 420, minHeight: 320)
            #endif
            .resizingNavigationTitle("Speakers")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { apply() }.fontWeight(.semibold)
                }
            }
            .onAppear { names = note.speakerNames }
        }
    }

    /// Rewrite the labels already in the transcript, so renaming takes effect
    /// without re-transcribing — the words are done, only the names change.
    private func apply() {
        var updated = note.transcript
        for generic in note.detectedSpeakers {
            let old = note.speakerNames[generic] ?? generic
            let new = (names[generic] ?? "").trimmingCharacters(in: .whitespaces)
            guard !new.isEmpty, new != old else { continue }
            updated = updated.replacingOccurrences(of: "\(old): ", with: "\(new): ")
        }
        note.transcript = updated
        if note.body.contains(":") { note.body = updated }
        note.speakerNames = names.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty }
        note.dateModified = Date()
        dismiss()
    }
}
