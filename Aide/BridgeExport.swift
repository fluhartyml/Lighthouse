//
//  BridgeExport.swift
//  Lighthouse
//
//  THE BRIDGE — the Mac build writing a plain-file surface that tmux Claude reads.
//
//  Michael, 2026-09-02: "the lighthouse has to be an iphone app for the human to go
//  out in the world but the mac app can be a bridge" — and the ask behind it: "i was
//  [wondering whether] tmux claude [could] access the lighthouse with ease like he is
//  able to with cliclaude.apartment."
//
//  WHY FILES AND NOT AN API. The apartment works because it is plain text on disk:
//  greppable, readable by any tool or any future assistant, no server to keep running,
//  no auth, nothing that has to be awake. This gives Lighthouse the same surface. An
//  HTTP endpoint would have been the obvious reading of the word "API" and the wrong
//  one — it would only answer while the app was running AND listening AND reachable.
//
//  macOS ONLY, ON PURPOSE. The phone is where data is born (HealthKit, camera,
//  location, recordings); the Mac is where it becomes readable. The iOS build writing
//  into its own sandbox container would produce a file nothing could ever read.
//
//  WHERE IT LANDS — inside the app's own sandbox container:
//    ~/Library/Containers/com.lighthouse.aide/Data/Library/Application Support/Bridge/
//  Readable by the user's own processes, so this needs NO new entitlement and no
//  folder-picking. Ugly path, but the reader is a CLI and does not care.
//
//  ⚠️ THE VAULT ONLY. This writes SwiftData/CloudKit records. It deliberately carries
//  NO HealthKit data: the health section is a live shell that persists nothing
//  (HEALTH-INTEGRATION-MAP.md §2, §7), and macOS has no HealthKit at all. Health
//  reaching this Mac is a separate decision, not something to let leak in here.
//

import Foundation
import SwiftData

#if os(macOS)

enum BridgeExport {

    /// The bridge folder, created on first use.
    static func directory() throws -> URL {
        let base = try FileManager.default.url(for: .applicationSupportDirectory,
                                               in: .userDomainMask,
                                               appropriateFor: nil,
                                               create: true)
        let dir = base.appendingPathComponent("Bridge", isDirectory: true)
        if !FileManager.default.fileExists(atPath: dir.path) {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }
        return dir
    }

    /// Write `status.md`.
    ///
    /// This is deliberately the WHOLE of step one. It proves the chain end to end —
    /// app runs, sees the store, writes to disk, Claude reads it — while adding
    /// nothing that would need unpicking if any link fails.
    ///
    /// Call it AFTER the seeder, not from `init`: the seeder waits on the CloudKit
    /// import, so counts taken before it are honestly zero and misleadingly so.
    static func writeStatus(container: ModelContainer, cloudKitAvailable: Bool) {
        do {
            let context = ModelContext(container)

            // -1 means the fetch itself failed, which is a different fact from 0.
            func count<T: PersistentModel>(_ type: T.Type) -> Int {
                (try? context.fetchCount(FetchDescriptor<T>())) ?? -1
            }

            let stamp = ISO8601DateFormatter().string(from: Date())
            let text = """
            # Lighthouse — bridge status

            written:   \(stamp)
            build:     \(buildStamp())
            host:      \(ProcessInfo.processInfo.hostName)
            cloudkit:  \(cloudKitAvailable ? "on" : "LOCAL-ONLY — not syncing")

            ## record counts

            folders:       \(count(Folder.self))
            vault items:   \(count(VaultItem.self))
            media assets:  \(count(MediaAsset.self))
            notes:         \(count(Note.self))

            ---

            Written by the Mac build of Lighthouse on launch, after the CloudKit
            import has been waited for. A count of -1 means the fetch failed, which
            is not the same as zero.

            This file carries VAULT records only. No HealthKit data passes through
            here — see HEALTH-INTEGRATION-MAP.md.
            """

            let url = try directory().appendingPathComponent("status.md")
            try text.write(to: url, atomically: true, encoding: .utf8)
            print("🌉 [Lighthouse] Bridge wrote \(url.path)")
        } catch {
            // Fail-safe: the bridge is purely additive. If it cannot write, say so
            // in the console and let the app carry on. It must never be able to
            // take Lighthouse down.
            print("⚠️ [Lighthouse] Bridge write FAILED: \(error)")
        }
    }

    // ── CONTENT ────────────────────────────────────────────────────────────────
    //
    // Step two. status.md proved the pipe; this makes it useful — the records
    // themselves, as plain markdown Claude can read and grep.
    //
    // ⛔ THREE THINGS ARE DELIBERATELY NOT EXPORTED, and this is the important part
    // of the file:
    //
    //   1. `VaultItem.pin` — NEVER read, never written, not even redacted. These
    //      files land in Application Support, readable by anything running as him.
    //      Writing a PIN there would take material he keeps behind Face ID and drop
    //      it into plain text. There must never be a flag that turns this on.
    //   2. Folders with `requiresAuth` — name and count only, no contents. The lock
    //      on the folder means something; the bridge must not be a way around it.
    //   3. `imageData` — binary and large, and a bridge is for reading, not for
    //      duplicating the vault.
    //
    // → feedback_no_secrets_in_repo · the vault's own Face ID gate

    /// Write the folder index plus one file per note and per vault item.
    static func writeContent(container: ModelContainer) {
        do {
            let context = ModelContext(container)
            let dir = try directory()

            // ── folders.md — the index ──
            let folders = (try? context.fetch(FetchDescriptor<Folder>())) ?? []
            var index = """
            # Lighthouse — folders

            \(folders.count) folders. A locked folder shows its count and nothing else.

            """
            for f in folders.sorted(by: { $0.sortOrder < $1.sortOrder }) {
                let n = f.items?.count ?? 0
                let lock = f.requiresAuth ? "  🔒 LOCKED — contents not exported" : ""
                index += "\n- **\(f.name)** · template `\(f.templateRaw)` · \(n) items\(lock)"
            }
            try index.write(to: dir.appendingPathComponent("folders.md"),
                            atomically: true, encoding: .utf8)

            // ── notes ──
            let notesDir = dir.appendingPathComponent("notes", isDirectory: true)
            try? FileManager.default.createDirectory(at: notesDir, withIntermediateDirectories: true)
            let notes = (try? context.fetch(FetchDescriptor<Note>())) ?? []
            let stampFmt = DateFormatter()
            stampFmt.dateFormat = "yyyy-MM-dd HH:mm"
            for note in notes {
                var body = """
                # \(note.displayTitle)

                created:  \(stampFmt.string(from: note.dateCreated))
                modified: \(stampFmt.string(from: note.dateModified))
                origin:   \(note.origin.isEmpty ? "—" : note.origin)

                ---

                \(note.body)
                """
                if !note.transcript.isEmpty {
                    body += "\n\n## transcript\n\n\(note.transcript)"
                }
                if note.hasAudio {
                    body += "\n\n_audio: \(note.audioFileName) · \(Int(note.audioDurationSeconds))s_"
                }
                let safe = note.displayTitle
                    .replacingOccurrences(of: "/", with: "-")
                    .prefix(60)
                let name = "\(stampFmt.string(from: note.dateCreated).replacingOccurrences(of: ":", with: "")) \(safe).md"
                try? body.write(to: notesDir.appendingPathComponent(name),
                                atomically: true, encoding: .utf8)
            }

            // ── vault items, from UNLOCKED folders only, never the pin ──
            let itemsDir = dir.appendingPathComponent("items", isDirectory: true)
            try? FileManager.default.createDirectory(at: itemsDir, withIntermediateDirectories: true)
            var exported = 0, withheld = 0
            for folder in folders {
                guard let items = folder.items else { continue }
                if folder.requiresAuth { withheld += items.count; continue }
                for item in items {
                    var body = """
                    # \(item.title)

                    folder:   \(folder.name)
                    created:  \(stampFmt.string(from: item.dateCreated))
                    modified: \(stampFmt.string(from: item.dateModified))

                    """
                    if item.isContact {
                        body += """
                        person:  \(item.contactPersonName)
                        company: \(item.contactCompanyName)
                        phone:   \(item.contactPhone)
                        email:   \(item.contactEmail)
                        address: \(item.contactAddress)
                        website: \(item.contactWebsite)

                        """
                    }
                    body += "---\n\n\(item.notes)\n"
                    // NOTE: item.pin is not referenced anywhere in this file. Keep it that way.
                    let safe = item.title.replacingOccurrences(of: "/", with: "-").prefix(60)
                    let name = "\(folder.name) — \(safe).md"
                    try? body.write(to: itemsDir.appendingPathComponent(name),
                                    atomically: true, encoding: .utf8)
                    exported += 1
                }
            }
            print("🌉 [Lighthouse] Bridge content: \(folders.count) folders, \(notes.count) notes, \(exported) items (\(withheld) withheld — locked)")
        } catch {
            print("⚠️ [Lighthouse] Bridge content FAILED: \(error)")
        }
    }

    /// When this binary was actually built — read from the executable's own
    /// modification date, mirroring `AideApp.buildStamp()` so the bridge needs no
    /// change to that type's visibility.
    private static func buildStamp() -> String {
        guard let exe = Bundle.main.executableURL,
              let attrs = try? FileManager.default.attributesOfItem(atPath: exe.path),
              let built = attrs[.modificationDate] as? Date else { return "unknown" }
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: built)
    }
}

#endif
