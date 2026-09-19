//
//  ShareViewController.swift
//  Lighthouse Share Extension
//
//  The share receptacle. Michael, 2026-09-19 07:09: "we need to add a share receptical
//  to these apps so i can share emails and messages" — 07:12: "add it to lighthouses
//  actual code" — and 07:21, choosing the inbox over moving the vault: "sounds good".
//
//  ── WHY AN INBOX, AND NOT THE VAULT DIRECTLY ───────────────────────────────────
//  An extension runs in its own process and cannot see the app's SwiftData + CloudKit
//  store. Reaching it would mean MOVING the live store into an App Group — a storage
//  change against his real vault, where "a mistake is a lost write, not a wrong pixel"
//  (DEVELOPER-NOTES, 2026-08-23). So this only saves the share into an inbox; Lighthouse
//  imports it into the Notes folder the next time it opens. The vault never moves.
//
//  Built first in Throw Away (build 6, da6f5ca) and carried here.
//
//  ⚠️ THE INBOX FORMAT IS WRITTEN HERE AND READ IN `Aide/SharedInbox.swift`.
//  They are two files because they are two targets; change one, change the other.
//

import UIKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - The inbox, writer side

enum ShareInbox {
    static let groupID = "group.com.lighthouse.aide"

    static var folder: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    /// `2026-09-19-0712-33-1a2b` — sorts in the order he shared things, so the
    /// imports land in the Notes folder in the order they were shared.
    static func itemName(at date: Date = Date()) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd-HHmm-ss"
        let tail = UUID().uuidString.prefix(4).lowercased()
        return "\(f.string(from: date))-\(tail)"
    }
}

// MARK: - Loading what was shared

@MainActor
@Observable
final class ShareModel {
    enum Phase { case loading, ready, saving, saved, failed(String) }

    var phase: Phase = .loading
    var note = ""
    /// One line per thing that will be sent, so he can see what the sheet caught
    /// before he commits — a Messages share that caught only the link and not the text
    /// is something he should see here, not discover in the vault later.
    var summary: [String] = []

    private let name = ShareInbox.itemName()
    private var staging: URL?
    private var texts: [String] = []

    func load(from context: NSExtensionContext?) {
        guard let inbox = ShareInbox.folder else {
            phase = .failed("Lighthouse's inbox is not available. The App Group may not be set up for this build.")
            return
        }
        let staging = inbox.appendingPathComponent(".staging-\(name)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        } catch {
            phase = .failed(error.localizedDescription)
            return
        }
        self.staging = staging

        let items = (context?.inputItems as? [NSExtensionItem]) ?? []
        Task {
            for item in items {
                // Messages and Mail often put the selected text here rather than in an
                // attachment. Keep it; duplicates are dropped below.
                if let body = item.attributedContentText?.string { addText(body) }
                for provider in item.attachments ?? [] {
                    await take(provider, into: staging)
                }
            }
            if summary.isEmpty && texts.isEmpty {
                phase = .failed("Nothing in that share could be read.")
            } else {
                phase = .ready
            }
        }
    }

    private func addText(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !texts.contains(text) else { return }
        texts.append(text)
        let first = text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
        summary.append("Text: \(first.prefix(60))\(first.count > 60 ? "…" : "")")
    }

    private func take(_ provider: NSItemProvider, into staging: URL) async {
        let types = provider.registeredContentTypes

        // A real payload — a photo, a PDF, an attachment — is copied as a file. Checked
        // FIRST because an image also registers types that look like text or URLs.
        if let fileType = types.first(where: { $0.conforms(to: .data) && !$0.conforms(to: .text) && !$0.conforms(to: .url) }) {
            if let copied = await Self.copyFile(from: provider, type: fileType, into: staging, index: summary.count) {
                summary.append("File: \(copied)")
                return
            }
        }
        if types.contains(where: { $0.conforms(to: .text) }),
           let text = await Self.loadText(from: provider, type: .plainText) {
            addText(text)
            return
        }
        if types.contains(where: { $0.conforms(to: .url) }),
           let text = await Self.loadText(from: provider, type: .url) {
            addText(text)
        }
    }

    /// Copies the provider's file into staging. The URL iOS hands over is only valid
    /// inside the callback, so the copy has to happen there.
    nonisolated private static func copyFile(from provider: NSItemProvider, type: UTType, into staging: URL, index: Int) async -> String? {
        await withCheckedContinuation { (continuation: CheckedContinuation<String?, Never>) in
            _ = provider.loadFileRepresentation(for: type, openInPlace: false) { url, _, _ in
                guard let url else { continuation.resume(returning: nil); return }
                // The index keeps two attachments both called "image.jpeg" apart.
                let name = "\(index + 1)-\(url.lastPathComponent)"
                let target = staging.appendingPathComponent(name)
                do {
                    try FileManager.default.copyItem(at: url, to: target)
                    continuation.resume(returning: url.lastPathComponent)
                } catch {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    nonisolated private static func loadText(from provider: NSItemProvider, type: UTType) async -> String? {
        guard let item = try? await provider.loadItem(forTypeIdentifier: type.identifier) else { return nil }
        switch item {
        case let s as String: return s
        case let a as NSAttributedString: return a.string
        case let u as URL: return u.isFileURL ? nil : u.absoluteString
        case let d as Data: return String(data: d, encoding: .utf8)
        default: return nil
        }
    }

    /// Writes the text and note beside the files, then renames the staging folder into
    /// place in one step — so the app can never pick up an item that is half written.
    func save() -> Bool {
        guard let staging, let inbox = ShareInbox.folder else { return false }
        phase = .saving
        do {
            if !texts.isEmpty {
                try texts.joined(separator: "\n\n---\n\n")
                    .write(to: staging.appendingPathComponent("shared.txt"), atomically: true, encoding: .utf8)
            }
            let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                try trimmed.write(to: staging.appendingPathComponent("note.txt"), atomically: true, encoding: .utf8)
            }
            try FileManager.default.moveItem(at: staging, to: inbox.appendingPathComponent(name, isDirectory: true))
            self.staging = nil
            phase = .saved
            return true
        } catch {
            phase = .failed(error.localizedDescription)
            return false
        }
    }

    /// Cancel leaves nothing behind.
    func discard() {
        if let staging { try? FileManager.default.removeItem(at: staging) }
        staging = nil
    }
}

// MARK: - The sheet

struct ShareSheetView: View {
    @Bindable var model: ShareModel
    let onCancel: () -> Void
    let onDone: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section("Sending") {
                    switch model.phase {
                    case .loading:
                        ProgressView()
                    case .failed(let why):
                        Text(why).foregroundStyle(.red)
                    default:
                        ForEach(model.summary, id: \.self) { Text($0).lineLimit(2) }
                    }
                }
                Section {
                    TextField("Add a note (optional)", text: $model.note, axis: .vertical)
                        .lineLimit(1...5)
                } footer: {
                    Text("It goes into your Notes folder the next time you open Lighthouse.")
                }
            }
            .navigationTitle("Lighthouse")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { model.discard(); onCancel() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") { if model.save() { onDone() } }
                        .disabled(!isReady)
                }
            }
        }
    }

    private var isReady: Bool {
        if case .ready = model.phase { return true }
        return false
    }
}

// MARK: - Principal class

final class ShareViewController: UIViewController {
    private let model = ShareModel()

    override func viewDidLoad() {
        super.viewDidLoad()
        model.load(from: extensionContext)
        let root = ShareSheetView(
            model: model,
            onCancel: { [weak self] in
                self?.extensionContext?.cancelRequest(withError: CocoaError(.userCancelled))
            },
            onDone: { [weak self] in
                self?.extensionContext?.completeRequest(returningItems: nil)
            }
        )
        let host = UIHostingController(rootView: root)
        addChild(host)
        host.view.frame = view.bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(host.view)
        host.didMove(toParent: self)
    }
}
