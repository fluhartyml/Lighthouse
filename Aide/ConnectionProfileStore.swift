//
//  ConnectionProfileStore.swift
//  Lighthouse
//
//  More than one saved connection. Michael, 2026-09-13: "can you make it save more
//  than one connection?"
//
//  He has two machines answering to SSH — the MacBook and the Mac mini (Lab A) — and
//  reaching the second one is the whole reason the terminal exists: "if it echoes i
//  can talk to lab a." One stored profile meant retyping a host to change machines.
//
//  ⚠️ MIGRATION IS THE DANGEROUS PART, AND IT HAS BITTEN HIM BEFORE.
//  `Connection.swift` carries a long comment about the day a new field made every
//  stored profile fail to decode — silently, because the call site used `try?` — and
//  "Michael's saved Mac vanished." Moving from ONE stored profile to a LIST is a
//  bigger version of exactly that risk.
//
//  So the old single-profile key is not deleted and not ignored. It is read, carried
//  into the list, and LEFT ON DISK. If anything about this goes wrong, his original
//  settings are still sitting at the old key untouched.
//

import Foundation
import SwiftUI

@MainActor
@Observable
final class ConnectionProfileStore {

    /// Where the list lives now.
    private static let listKey = "connectionProfiles"
    /// Where the single profile used to live. Read for migration, never written.
    private static let legacyKey = "connectionProfile"
    /// Which one the terminal is pointed at.
    private static let selectionKey = "selectedConnectionProfile"

    private(set) var profiles: [ConnectionProfile] = []
    var selectedID: UUID? {
        didSet { persistSelection() }
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        load()
    }

    /// The profile the terminal should use. Falls back to the first rather than to
    /// nothing, so a stale or deleted selection cannot leave the room unusable.
    var selected: ConnectionProfile? {
        if let selectedID, let hit = profiles.first(where: { $0.id == selectedID }) { return hit }
        return profiles.first
    }

    // MARK: - Editing

    func add(_ profile: ConnectionProfile = ConnectionProfile()) -> ConnectionProfile {
        var new = profile
        // A fresh id even when copying an existing profile — two entries sharing one id
        // would make selection and deletion pick arbitrarily.
        new.id = UUID()
        if new.name.trimmingCharacters(in: .whitespaces).isEmpty { new.name = "New Connection" }
        profiles.append(new)
        selectedID = new.id
        persist()
        return new
    }

    func update(_ profile: ConnectionProfile) {
        guard let i = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        profiles[i] = profile
        persist()
    }

    /// Removes the profile but NOT its keychain password.
    ///
    /// Deliberate: the keychain item is keyed `user@host:port`, so deleting a profile
    /// he is about to re-add would throw away a password he would then have to retype.
    /// A saved password for a machine he still owns is not litter.
    func delete(_ profile: ConnectionProfile) {
        profiles.removeAll { $0.id == profile.id }
        if selectedID == profile.id { selectedID = profiles.first?.id }
        persist()
    }

    // MARK: - Storage

    private func load() {
        if let data = defaults.data(forKey: Self.listKey),
           let decoded = try? JSONDecoder().decode([ConnectionProfile].self, from: data),
           !decoded.isEmpty {
            profiles = decoded
        } else {
            profiles = migratedFromLegacy()
        }

        if let raw = defaults.string(forKey: Self.selectionKey), let id = UUID(uuidString: raw) {
            selectedID = id
        } else {
            selectedID = profiles.first?.id
        }
    }

    /// Carry the single stored profile into the list, or start with one blank entry.
    ///
    /// The legacy key is read and left alone — see the file header. Nothing here
    /// deletes it.
    private func migratedFromLegacy() -> [ConnectionProfile] {
        guard let data = defaults.data(forKey: Self.legacyKey),
              let old = try? JSONDecoder().decode(ConnectionProfile.self, from: data),
              old.isComplete || !old.host.isEmpty
        else {
            return [ConnectionProfile()]
        }
        return [old]
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(profiles) else { return }
        defaults.set(data, forKey: Self.listKey)
    }

    private func persistSelection() {
        defaults.set(selectedID?.uuidString, forKey: Self.selectionKey)
    }
}
