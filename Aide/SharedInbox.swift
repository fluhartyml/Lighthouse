//
//  SharedInbox.swift
//  Lighthouse
//
//  The app's half of the share receptacle. Michael, 2026-09-19: "we need to add a
//  share receptical to these apps so i can share emails and messages" · "add it to
//  lighthouses actual code" · and, choosing the inbox over moving the vault into an App
//  Group: "sounds good".
//
//  The Share Extension saves each share as one folder in the App Group's `Inbox`: the
//  files he shared, `shared.txt` for text and links, `note.txt` if he typed a note.
//  This turns each folder into ONE record in his Notes folder.
//
//  ⚠️ THE FORMAT IS WRITTEN IN `Share Extension/ShareViewController.swift`. Two files
//  because they are two targets; change one, change the other.
//
//  ⚠️ THE VAULT NEVER MOVES. The live SwiftData + CloudKit store stays exactly where it
//  is; only this small inbox is shared with the extension. That was the whole reason
//  for choosing it (DEVELOPER-NOTES, "A share-accepting point", 2026-08-23).
//
//  ⚠️ AN INBOX ITEM IS DELETED ONLY AFTER ITS RECORD IS SAVED. If the save fails the
//  record is taken back out and the item waits for the next launch.
//
//  ⚠️ NO NEW FOLDER IS EVER CREATED HERE. Shares go into the existing Notes folder; if
//  there is none, they wait in the inbox. A folder named by code is a name he did not
//  choose.
//

import Foundation
import SwiftData
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
import PDFKit
#endif

enum SharedInbox {
    static let groupID = "group.com.lighthouse.aide"

    /// A long PDF becomes this many page images at most, and the record says so.
    static let maxPDFPages = 30

    struct Item {
        let folder: URL
        let note: String?
        let files: [URL]
    }

    static var folder: URL? {
        FileManager.default
            .containerURL(forSecurityApplicationGroupIdentifier: groupID)?
            .appendingPathComponent("Inbox", isDirectory: true)
    }

    /// Finished shares, oldest first. `.staging-…` folders are shares still being
    /// written, or abandoned by a sheet iOS killed, and are never picked up.
    static func pending() -> [Item] {
        guard let folder,
              let entries = try? FileManager.default.contentsOfDirectory(
                at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])
        else { return [] }

        return entries
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .map { dir in
                let contents = (try? FileManager.default.contentsOfDirectory(
                    at: dir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
                let note = (try? String(contentsOf: dir.appendingPathComponent("note.txt"), encoding: .utf8))?
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let files = contents
                    .filter { $0.lastPathComponent != "note.txt" }
                    .sorted { $0.lastPathComponent < $1.lastPathComponent }
                return Item(folder: dir, note: (note?.isEmpty ?? true) ? nil : note, files: files)
            }
    }

    /// The existing Notes folder: the one literally named "Notes" first, then the first
    /// folder explicitly created with the Notes template. Nil means "wait", not "make one".
    static func notesFolder(in context: ModelContext) -> Folder? {
        let folders = (try? context.fetch(FetchDescriptor<Folder>(sortBy: [SortDescriptor(\.sortOrder)]))) ?? []
        if let named = folders.first(where: { $0.name == "Notes" }) { return named }
        return folders.first(where: { $0.templateRaw == FolderTemplate.customNotes.rawValue })
    }

    /// Imports every waiting share. Returns how many records were made.
    @discardableResult
    static func importPending(into context: ModelContext) -> Int {
        #if os(iOS)
        let items = pending()
        guard !items.isEmpty, let notes = notesFolder(in: context) else { return 0 }

        var imported = 0
        for item in items {
            let content = read(item)
            let record = VaultItem(title: content.title, notes: content.body, folder: notes)
            record.appendPhotos(content.images, in: context)
            context.insert(record)
            do {
                try context.save()
                try? FileManager.default.removeItem(at: item.folder)
                imported += 1
            } catch {
                // Take the half-made record back out, photos included, so a retry on
                // the next launch does not leave a duplicate behind.
                for asset in MasterPhotoLibrary.assets(for: record.assetIDs, in: context) {
                    context.delete(asset)
                }
                context.delete(record)
                print("⚠️ [Lighthouse] Shared item not imported, left in the inbox: \(error)")
                break
            }
        }
        return imported
        #else
        return 0
        #endif
    }

    #if os(iOS)
    private struct Content {
        var title: String
        var body: String
        var images: [Data]
    }

    private static func read(_ item: Item) -> Content {
        var texts: [String] = []
        var images: [Data] = []
        var leftOut: [String] = []

        for file in item.files {
            let type = UTType(filenameExtension: file.pathExtension) ?? .data
            let name = displayName(of: file)

            if file.lastPathComponent == "shared.txt",
               let text = try? String(contentsOf: file, encoding: .utf8) {
                texts.append(text)
            } else if type.conforms(to: .image), let data = try? Data(contentsOf: file), UIImage(data: data) != nil {
                images.append(data)
            } else if type.conforms(to: .pdf), let pdf = PDFDocument(url: file) {
                let pages = min(pdf.pageCount, maxPDFPages)
                for index in 0..<pages {
                    if let page = pdf.page(at: index), let jpeg = render(page) { images.append(jpeg) }
                }
                if pdf.pageCount > pages {
                    leftOut.append("\(name): only the first \(pages) of \(pdf.pageCount) pages were imported.")
                }
            } else if type.conforms(to: .text) || file.pathExtension.lowercased() == "eml",
                      let text = try? String(contentsOf: file, encoding: .utf8) {
                texts.append("── \(name) ──\n\(text)")
            } else {
                leftOut.append("\(name) was not imported. Lighthouse keeps text, photos and PDF pages.")
            }
        }

        let shared = texts.joined(separator: "\n\n")
        let stamp = Date().formatted(date: .abbreviated, time: .shortened)
        let title = firstLine(of: item.note) ?? firstLine(of: shared) ?? "Shared \(stamp)"

        var parts: [String] = []
        if let note = item.note { parts.append(note) }
        if !shared.isEmpty { parts.append(shared) }
        parts.append(contentsOf: leftOut)
        parts.append("Shared to Lighthouse \(stamp)")

        return Content(title: title, body: parts.joined(separator: "\n\n"), images: images)
    }

    /// The extension prefixes each file with its position ("2-report.pdf") to keep two
    /// files of the same name apart. The record shows the name he would recognise.
    private static func displayName(of file: URL) -> String {
        let name = file.lastPathComponent
        guard let dash = name.firstIndex(of: "-"), Int(name[..<dash]) != nil else { return name }
        return String(name[name.index(after: dash)...])
    }

    private static func firstLine(of text: String?) -> String? {
        guard let line = text?
            .split(whereSeparator: \.isNewline)
            .map({ $0.trimmingCharacters(in: .whitespaces) })
            .first(where: { !$0.isEmpty })
        else { return nil }
        return line.count > 60 ? String(line.prefix(60)) + "…" : line
    }

    /// One PDF page as a JPEG, 2000 px on the long edge — the same size Shell Citadel
    /// settled on for "small print survives, the file stays sendable".
    private static func render(_ page: PDFPage) -> Data? {
        let bounds = page.bounds(for: .mediaBox)
        guard bounds.width > 0, bounds.height > 0 else { return nil }
        let scale = 2000 / max(bounds.width, bounds.height)
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        let format = UIGraphicsImageRendererFormat.default()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            UIColor.white.setFill()
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.cgContext.translateBy(x: 0, y: size.height)
            ctx.cgContext.scaleBy(x: scale, y: -scale)
            page.draw(with: .mediaBox, to: ctx.cgContext)
        }
        return image.jpegData(compressionQuality: 0.8)
    }
    #endif
}
