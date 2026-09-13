//
//  ConnectionsListView.swift
//  Lighthouse
//
//  The list of saved machines. Added 2026-09-13: "can you make it save more than one
//  connection?"
//
//  Tapping a row both SELECTS it and opens it for editing, rather than having a
//  separate select gesture. There are two machines in this house, not twenty — a
//  dedicated selection affordance would be ceremony around a two-item list.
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
                    Button {
                        store.selectedID = profile.id
                        password = CredentialStore.password(for: profile) ?? ""
                        editing = profile
                    } label: {
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(profile.name.isEmpty ? "Untitled" : profile.name)
                                    .foregroundStyle(.primary)
                                Text(summary(for: profile))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if store.selected?.id == profile.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                }
                .onDelete { offsets in
                    for i in offsets { store.delete(store.profiles[i]) }
                }
            } footer: {
                Text("The checked machine is the one the terminal connects to. "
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

    /// Enough to tell two machines apart at a glance — which is the entire job of
    /// this row, given both are called some variation of "Claude".
    private func summary(for profile: ConnectionProfile) -> String {
        let who = profile.username.isEmpty ? "?" : profile.username
        let where_ = profile.host.isEmpty ? "no address" : profile.host
        return "\(who)@\(where_) · \(profile.tmuxSession)"
    }
}
