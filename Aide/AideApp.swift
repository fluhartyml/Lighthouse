//
//  AideApp.swift
//  Lighthouse
//
//  Created by Michael Fluharty on 6/26/26.
//

import SwiftUI
import SwiftData

@main
struct AideApp: App {
    let sharedModelContainer: ModelContainer
    /// Whether the store is mirroring to CloudKit (vs. the local-only fallback).
    /// The seeder needs this to know whether to wait for an initial cloud import.
    let cloudKitAvailable: Bool

    /// Shared lock state for folders that require Face ID. Starts locked, so
    /// protected folders need their own unlock even after the app-entry lock.
    @State private var vaultLock = VaultLock()

    init() {
        let schema = Schema([
            Folder.self,
            VaultItem.self,
            MediaAsset.self,
            VaultMetadata.self,
            // Notes became real records on 2026-08-20 ("notes should work like a
            // vault"). Purely additive and every property is defaulted, so this
            // migrates a live CloudKit store without a versioned schema.
            Note.self,
        ])
        // Sync across the user's devices via CloudKit, using the container
        // declared in the entitlement (iCloud.com.lighthouse.aide).
        // All @Model properties are defaulted/optional, as CloudKit requires.
        let cloudConfiguration = ModelConfiguration(
            schema: schema,
            isStoredInMemoryOnly: false,
            cloudKitDatabase: .automatic
        )

        do {
            sharedModelContainer = try ModelContainer(for: schema, configurations: [cloudConfiguration])
            cloudKitAvailable = true
            print("☁️ [Lighthouse] CloudKit ModelContainer initialized — sync is ON (container iCloud.com.lighthouse.aide).")
            print("🔖 [Lighthouse] Build \(Self.buildStamp())")
        } catch {
            // Fail-safe: if CloudKit mirroring can't start (no iCloud account,
            // container not yet provisioned, offline first launch), fall back to
            // a local-only store rather than crashing. Data is preserved on this
            // device; it simply won't sync until CloudKit becomes available.
            print("⚠️ [Lighthouse] CloudKit container FAILED — running LOCAL-ONLY (no iCloud sync). Reason: \(error)")
            let localConfiguration = ModelConfiguration(
                schema: schema,
                isStoredInMemoryOnly: false,
                cloudKitDatabase: .none
            )
            do {
                sharedModelContainer = try ModelContainer(for: schema, configurations: [localConfiguration])
                cloudKitAvailable = false
            } catch {
                fatalError("Could not create ModelContainer: \(error)")
            }
        }
    }

    /// When this binary was actually built.
    ///
    /// Added 2026-08-20 after several rounds of "is that fix even on your phone?"
    /// cost more time than the fixes did. Michael pastes the launch console
    /// anyway, so stamping the build there answers it without either of us
    /// guessing. Read from the executable's own modification date, so it needs no
    /// build-phase script and no version bumping to stay honest.
    private static func buildStamp() -> String {
        guard let exe = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: exe.path),
              let built = attrs[.modificationDate] as? Date else { return "unknown" }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: built)
    }

    var body: some Scene {
        WindowGroup {
            LockScreenView()
                .environment(vaultLock)
                .task {
                    // Decide whether to create starter folders based on iCloud's
                    // actual state (after import), not the momentarily-empty store.
                    await DefaultFolderSeeder.shared.seedIfNeeded(
                        container: sharedModelContainer,
                        cloudKitAvailable: cloudKitAvailable
                    )
                    // Carry any tags a user set before this version (stored
                    // locally in UserDefaults) onto the CloudKit-synced marker
                    // once. Runs after seeding so the marker exists.
                    QuickTagStore.migrateFromAppStorageIfNeeded(container: sharedModelContainer)
                }
        }
        .modelContainer(sharedModelContainer)
        // Continuity Camera ("Import from iPhone or iPad") removed: with CloudKit
        // sync on, a document captured on the iPhone already appears on the Mac,
        // so the Mac's iPhone-camera import path was redundant. USB/network
        // scanning stays (ScannerSheet).
    }
}
