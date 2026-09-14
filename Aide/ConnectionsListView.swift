//
//  ConnectionsListView.swift
//  Lighthouse
//
//  The saved machines, as cards. Added 2026-09-13: "can you make it save more than one
//  connection?"
//
//  ─────────────────────────────────────────────────────────────────────────────
//  ⛔ THE GESTURES ARE HIS, AND THEY ARE NOT THE ONES THIS FILE STARTED WITH.
//
//  Michael, 2026-09-14:
//    "the connections cards are selected by tap to activate which connection will be
//     used swipe to delete and long press to edit ( can you put copy button in the card
//     and the long press only opens the card for editing"
//
//      TAP        → activate. Nothing else. This is the connection the bolt will dial.
//      SWIPE      → delete.
//      LONG PRESS → open the card for editing. ONLY that.
//      COPY       → a BUTTON on the card, not a gesture and not a menu item.
//
//  ⚠️ WHAT THIS REPLACED, AND WHY IT WAS WRONG. One tap used to do BOTH — select the
//  machine and open its editor. The old note here argued that "there are two machines in
//  this house, not twenty", so a separate selection affordance would be ceremony. That
//  reasoning holds for a list you only ever edit; it fails for one you SWITCH between.
//  Choosing which machine to dial should not make you close an editor you never asked
//  for, and it should not put the fields one slip of a thumb away from being changed.
//
//  ⚠️ AND IT IS DELIBERATELY SIMPLER THAN SHELL CITADEL'S. There, a long press opens a
//  context menu holding Edit / Copy / Delete. He asked for the menu to go: long press
//  goes STRAIGHT to editing, and Copy becomes something visible on the card. A gesture
//  that opens a list of gestures is a menu wearing a disguise.
//  ─────────────────────────────────────────────────────────────────────────────
//

import SwiftUI

struct ConnectionsListView: View {

    @Bindable var store: ConnectionProfileStore
    @Environment(\.dismiss) private var dismiss

    @State private var editing: ConnectionProfile?
    @State private var password = ""

    var body: some View {
        List {
            Section {
                ForEach(store.profiles) { profile in
                    card(for: profile)
                        // ⚠️ contentShape FIRST, or the taps only land on the glyph and
                        // the text. A row is mostly empty space, and empty space in a
                        // stack is not hit-testable by default — which on a phone reads
                        // as "it works sometimes".
                        .contentShape(Rectangle())
                        .onTapGesture { store.selectedID = profile.id }
                        // ⛔ LONG PRESS OPENS THE EDITOR AND DOES NOTHING ELSE.
                        .onLongPressGesture { openForEditing(profile) }
                }
                // Swipe to delete. The store deliberately keeps the keychain password —
                // it is keyed user@host:port, so re-adding the same machine does not
                // cost him a retype.
                .onDelete { offsets in
                    for i in offsets { store.delete(store.profiles[i]) }
                }
            } header: {
                InfoSectionHeader("Machines", info: "Tap a card to make it the machine the lightning bolt connects to. "
                     + "Long press to edit it, swipe to delete it. Copy duplicates a machine without changing which one is active. "
                     + "Passwords are kept per machine in this device's Keychain, "
                     + "so deleting a connection does not throw its password away.")
            }

            Section {
                Button {
                    let new = store.add()
                    password = ""
                    editing = new
                } label: {
                    Label("Add Connection", systemImage: "plus")
                }
            }
        }
        .navigationTitle("Connections")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
        .sheet(item: $editing) { profile in
            NavigationStack {
                // Bound through a local copy so edits land back on the store when the
                // sheet closes. ConnectionSettingsView brings its own Done — do NOT add
                // a second one here; that is the duplicate caught on 2026-09-13.
                ConnectionSettingsView(
                    profile: Binding(
                        get: { store.profiles.first(where: { $0.id == profile.id }) ?? profile },
                        set: { store.update($0) }
                    ),
                    password: $password
                )
            }
            .onDisappear {
                guard let current = store.profiles.first(where: { $0.id == profile.id }) else { return }
                if !password.isEmpty {
                    _ = CredentialStore.save(password: password, for: current)
                }
            }
        }
    }

    // MARK: - The card

    /// ⚠️ HIS EMBELLISHMENT, CARRIED OVER: "you can embellish each card with teletype
    /// icons." The same glyph marks the button that opens this sheet, so the control and
    /// its destination are one picture rather than two.
    private func card(for profile: ConnectionProfile) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "teletype")
                .font(.title3)
                .foregroundStyle(.secondary)

            VStack(alignment: .leading, spacing: 2) {
                Text(profile.name.isEmpty ? "Untitled" : profile.name)
                    .foregroundStyle(.primary)
                Text(summary(for: profile))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }

            Spacer(minLength: 8)

            // ⛔ .borderless IS LOAD-BEARING. A plain Button inside a List row hands its
            // taps to the ROW, so copying would have quietly activated the machine
            // instead — the two gestures would have fought and the row would have won.
            Button { duplicate(profile) } label: {
                Image(systemName: "doc.on.doc")
                    .font(.body)
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.tint)
            .accessibilityLabel("Copy \(profile.name.isEmpty ? "connection" : profile.name)")

            // The check is the answer to "which one will the bolt dial", so it is the
            // last thing on the row — where his thumb is not covering it.
            Image(systemName: "checkmark")
                .foregroundStyle(.tint)
                .opacity(store.selected?.id == profile.id ? 1 : 0)
        }
        .padding(.vertical, 2)
    }

    // MARK: - Actions

    private func openForEditing(_ profile: ConnectionProfile) {
        password = CredentialStore.password(for: profile) ?? ""
        editing = profile
    }

    /// Duplicate a machine so a near-identical one is a rename away rather than a full
    /// retype — the same host with a different tmux session is the common case here.
    ///
    /// ⚠️ THE COPY DOES NOT STEAL THE SELECTION. `store.add` selects whatever it adds,
    /// which is right for a NEW connection and wrong for a copy: pressing Copy must not
    /// silently change which machine the bolt dials. The previous selection is put back.
    ///
    /// The password needs no copying — the keychain item is keyed `user@host:port`, so a
    /// duplicate of the same machine already finds it.
    private func duplicate(_ profile: ConnectionProfile) {
        let keep = store.selectedID
        var copy = profile
        copy.name = (profile.name.isEmpty ? "Untitled" : profile.name) + " copy"
        _ = store.add(copy)
        store.selectedID = keep
    }

    /// Enough to tell two machines apart at a glance — which is the entire job of
    /// this row, given both are called some variation of "Claude".
    private func summary(for profile: ConnectionProfile) -> String {
        let who = profile.username.isEmpty ? "?" : profile.username
        let where_ = profile.host.isEmpty ? "no address" : profile.host
        return "\(who)@\(where_) · \(profile.tmuxSession)"
    }
}
