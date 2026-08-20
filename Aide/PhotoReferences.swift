//
//  PhotoReferences.swift
//  Lighthouse
//
//  Reference counting for the master photo library (Michael, 2026-08-19).
//
//  Every photo's bytes live once, in the master Photos folder, as a MediaAsset.
//  Records and journals keep ordered REFERENCES to it — never their own copies.
//  The rule Michael set:
//
//      remove a photo somewhere  → that reference drops
//      no references left        → the bytes are deleted, after a warning
//
//  "Last one out turns off the lights." The counting is what makes it safe: a
//  photo still used elsewhere is never destroyed by removing it from one place.
//  Without the count, deleting a scan from Cards would silently blank the same
//  scan still sitting on a contact — destruction at a distance, inside a vault.
//
//  The payoff is that ORPHANS CANNOT EXIST. A photo either belongs to something
//  or it does not exist, so there is no invisible pile accumulating behind a
//  hidden library, and no pruning screen to build. (Michael spotted the ordering
//  hazard himself: this has to exist BEFORE the library is hidden, or deleting a
//  contact would strand its photo somewhere unreachable.)
//

import Foundation
import SwiftData

enum PhotoReferences {

    // MARK: - Counting

    /// Every place that currently points at `assetID`, named for a warning the
    /// user can actually act on ("Used in Cards, Medical"). Reads both reference
    /// stores: an item's `assetIDs` and a photo-journal folder's `journalAssetIDs`.
    static func referrers(of assetID: UUID, in context: ModelContext) -> [String] {
        var names: [String] = []
        for item in (try? context.fetch(FetchDescriptor<VaultItem>())) ?? [] where item.assetIDs.contains(assetID) {
            names.append(item.title.isEmpty ? "Untitled" : item.title)
        }
        for folder in (try? context.fetch(FetchDescriptor<Folder>())) ?? [] where folder.journalAssetIDs.contains(assetID) {
            names.append(folder.name.isEmpty ? "Untitled folder" : folder.name)
        }
        return names
    }

    /// How many places point at this photo right now.
    static func count(of assetID: UUID, in context: ModelContext) -> Int {
        referrers(of: assetID, in: context).count
    }

    /// True when removing one more reference would destroy the photo for good —
    /// the moment that has to be said out loud before it happens.
    static func isLastReference(_ assetID: UUID, in context: ModelContext) -> Bool {
        count(of: assetID, in: context) <= 1
    }

    // MARK: - Collecting

    /// Delete any of `candidates` that nothing points at any more. Call it AFTER
    /// the references have been removed — deleting the record, emptying a folder,
    /// dropping a photo from an item. Returns how many were actually deleted.
    ///
    /// Never touches a photo something still uses, so it is safe to call with a
    /// generous list of candidates.
    @discardableResult
    static func deleteIfUnreferenced(_ candidates: [UUID], in context: ModelContext) -> Int {
        guard !candidates.isEmpty else { return 0 }
        let all = (try? context.fetch(FetchDescriptor<MediaAsset>())) ?? []
        let byID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var deleted = 0
        for id in Set(candidates) where count(of: id, in: context) == 0 {
            if let asset = byID[id] {
                context.delete(asset)
                deleted += 1
            }
        }
        return deleted
    }

    /// The photo references an item is about to take with it, gathered BEFORE the
    /// item is deleted so they can be swept up afterwards.
    static func assetIDs(carriedBy item: VaultItem) -> [UUID] { item.assetIDs }

    /// The photo references a folder is about to take with it: its own journal
    /// references plus every reference held by the items inside it.
    static func assetIDs(carriedBy folder: Folder) -> [UUID] {
        var ids = folder.journalAssetIDs
        for item in folder.items ?? [] { ids.append(contentsOf: item.assetIDs) }
        return ids
    }
}
