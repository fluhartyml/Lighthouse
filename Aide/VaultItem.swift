//
//  VaultItem.swift
//  Lighthouse
//
//  Created by Michael Fluharty on 4/16/26.
//

import Foundation
import SwiftData
import Contacts   // CNContact parsing is cross-platform; only ContactsUI is iOS-only

@Model
final class VaultItem {
    // Defaults are required so the model can mirror to CloudKit.
    var title: String = ""
    var notes: String = ""
    var pin: String = ""
    var dateCreated: Date = Date()
    var dateModified: Date = Date()

    @Attribute(.externalStorage)
    var imageData: [Data] = []

    /// Ordered references to photos owned by the MASTER Photos library (roadmap
    /// 2026-07-11: every photo used anywhere in Lighthouse is stored once in the
    /// master Photos folder; items hold references, not their own bytes). JSON
    /// [uuidString], CloudKit-safe, mirrors `Folder.journalAssetIDs`. `imageData`
    /// above is kept as a fallback for items not yet migrated to references.
    var assetIDsJSON: String = ""

    var assetIDs: [UUID] {
        get {
            guard let data = assetIDsJSON.data(using: .utf8),
                  let arr = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return arr.compactMap(UUID.init)
        }
        set {
            assetIDsJSON = (try? JSONEncoder().encode(newValue.map(\.uuidString)))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
    }

    /// Set once this item's photos have moved to the master-library reference
    /// model. While false, the legacy inline `imageData` is the source of truth;
    /// once true, `assetIDs` is — even when empty — so an emptied photo list never
    /// falls back to the retained-backup blobs. Additive/defaulted for CloudKit.
    var usesPhotoReferences: Bool = false

    /// This record's ordered NOTE references (notes live once in the master; records
    /// point at them, never hold them). JSON [uuidString], CloudKit-safe, and
    /// deliberately the same shape as `assetIDs` above — Michael asked for notes to
    /// work like the photo vault, so they are stored the way photos are stored.
    var noteIDsJSON: String = ""

    var noteIDs: [UUID] {
        get {
            guard let data = noteIDsJSON.data(using: .utf8),
                  let arr = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return arr.compactMap(UUID.init)
        }
        set {
            noteIDsJSON = (try? JSONEncoder().encode(newValue.map(\.uuidString)))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
    }

    /// Set once this record's note text has moved to the reference model. While
    /// false the legacy `notes` string is the source of truth; once true `noteIDs`
    /// is — even when empty — so a record whose notes were all deleted never falls
    /// back to the retained original text. Same contract as `usesPhotoReferences`,
    /// for the same reason. Additive/defaulted for CloudKit.
    var usesNoteReferences: Bool = false

    /// Vertical framing of the header image (the first attachment) within its
    /// banner: 0 = show the top, 0.5 = centered, 1 = show the bottom. Lets a tall
    /// portrait photo be panned so the right part lands in the banner.
    /// Defaulted for CloudKit; existing notes read back as centered.
    var headerVerticalBias: Double = 0.5
    /// Horizontal pan for the hero banner: 0 = show the left, 0.5 = centered,
    /// 1 = show the right. Lets a wide panorama be panned side to side.
    var headerHorizontalBias: Double = 0.5
    /// Extra zoom applied on top of the fill scale (1 = fill, up to ~4x). Pinch
    /// to zoom the hero so it can be reframed in any direction.
    var headerZoom: Double = 1.0

    // Manually tagged "created here" location (the Tag-location button on
    // Notes / Journal / Receipts). Optional so a record simply has no location
    // until the user taps to tag it; CloudKit-safe as optionals.
    var locationLatitude: Double?
    var locationLongitude: Double?

    // Secure-contact fields. Used when the item is a contact card (the name is
    // the item's `title`). Empty for a normal note. All defaulted for CloudKit.
    var contactPhone: String = ""
    var contactEmail: String = ""
    var contactAddress: String = ""

    /// True when this item is a secure contact card (drives the contact UI +
    /// share/add-to-Contacts actions). Defaulted for CloudKit.
    var isContact: Bool = false

    /// A contact carries TWO names, not one (Michael, 2026-08-19). Until now there
    /// was only `title`, holding whichever name the vCard import happened to put
    /// there — a practice on one card, a person on the next. That single missing
    /// field is the root cause of BOTH the "card shows the office, not the doctor"
    /// bug and the "Person/Business toggle does nothing" bug: the toggle had
    /// nothing to switch between. Both defaulted for CloudKit; both are filled
    /// from the stored vCard, which already carries them.
    var contactPersonName: String = ""
    var contactCompanyName: String = ""

    /// Which name this contact FILES under — the sort key and the name shown on
    /// top. `true` = file under the company, `false` = file under the person.
    ///
    /// This is a filing choice, NOT a statement about what the contact *is*, and
    /// it must stay in the user's hands: Michael puts *where he met someone* in
    /// the company field ("neighbor", "facebook", "target") and still files them
    /// under their own name. A toggle derived from "is the company field filled?"
    /// could never express that.
    ///
    /// Also drives which extra fields show: a business gets Website + Hours; a
    /// person gets a Relationship label. Defaulted for CloudKit.
    var isBusinessContact: Bool = false
    var contactWebsite: String = ""
    var contactHours: String = ""
    var contactRelationship: String = ""

    /// The FULL imported Apple Contacts card as a raw vCard (Apple's own lossless
    /// format). When a contact is pulled in from Apple Contacts we stash the exact
    /// vCard here so nothing is dropped — every phone/email/address with its label,
    /// birthday, job, company, department, URLs, social profiles. The detail view
    /// renders every field from this, and Share / Add-to-Contacts re-export it
    /// verbatim so it lands back in Apple Contacts identically. Empty for a
    /// hand-typed contact. Defaulted for CloudKit.
    var contactVCard: String = ""

    /// The phone number and email the user pinned as this card's primary, if any.
    /// Empty means "use the automatic pick" (see ContactCardService.preferredIndex).
    /// Michael's cards carry a dozen identifiers each — SMS shortcodes and no-reply
    /// addresses that are deliberately kept, because a text from that service then
    /// shows the practice's name and photo instead of an anonymous number. They are
    /// never deleted, only folded away. Defaulted for CloudKit.
    var contactPreferredPhone: String = ""
    var contactPreferredEmail: String = ""

    /// Which calendar this contact's appointments go to, remembered per contact
    /// (Michael, 2026-08-19). The vet's appointments land in his Vet calendar,
    /// the doctor's in the doctor calendar — set once, then automatic, rather
    /// than a picker he faces every single time. Same idea as Camera's Preserve
    /// Settings, except remembered per contact instead of one global last-used.
    /// Empty = use Lighthouse's own calendar. Defaulted for CloudKit.
    var preferredCalendarID: String = ""

    /// The name this contact files and sorts under, honouring `isBusinessContact`.
    /// Falls back through the other name and then `title`, so a card is never
    /// nameless however it was created.
    var filingName: String {
        let primary = isBusinessContact ? contactCompanyName : contactPersonName
        let secondary = isBusinessContact ? contactPersonName : contactCompanyName
        for candidate in [primary, secondary, title] where !candidate.trimmingCharacters(in: .whitespaces).isEmpty {
            return candidate
        }
        return title
    }

    /// The name shown UNDER the filing name, as context. Empty when there is no
    /// second name, or when it would just repeat the first.
    var secondaryName: String {
        let secondary = isBusinessContact ? contactPersonName : contactCompanyName
        let trimmed = secondary.trimmingCharacters(in: .whitespaces)
        return trimmed == filingName.trimmingCharacters(in: .whitespaces) ? "" : trimmed
    }

    /// The person name and the company name a stored vCard carries, as a pair.
    /// A vCard has always held both separately — the app simply never read them
    /// out, which is why one card ends up titled with a practice and the next
    /// with a person. Lives here rather than in ContactCardService because that
    /// file is iOS-only (ContactsUI is UIKit); CNContact parsing works on both.
    static func names(fromVCard vcard: String) -> (person: String, company: String)? {
        guard let data = vcard.data(using: .utf8),
              let c = (try? CNContactVCardSerialization.contacts(with: data))?.first
        else { return nil }
        var person = ""
        if c.isKeyAvailable(CNContactGivenNameKey) || c.isKeyAvailable(CNContactFamilyNameKey) {
            person = [c.givenName, c.middleName, c.familyName]
                .filter { !$0.isEmpty }
                .joined(separator: " ")
        }
        var company = ""
        if c.isKeyAvailable(CNContactOrganizationNameKey) { company = c.organizationName }
        return (person.trimmingCharacters(in: .whitespaces),
                company.trimmingCharacters(in: .whitespaces))
    }

    /// Fill the two name fields from the vCard this record already stores, but
    /// ONLY where they are still empty — never overwrite something the user typed.
    /// Called when a contact is opened, so existing cards fix themselves quietly
    /// instead of needing a migration pass (the same lazy approach the photo
    /// references use). Returns true if anything changed.
    @discardableResult
    func backfillNamesFromVCardIfNeeded() -> Bool {
        guard !contactVCard.isEmpty,
              contactPersonName.isEmpty || contactCompanyName.isEmpty,
              let parsed = VaultItem.names(fromVCard: contactVCard) else { return false }
        var changed = false
        if contactPersonName.isEmpty, !parsed.person.isEmpty {
            contactPersonName = parsed.person; changed = true
        }
        if contactCompanyName.isEmpty, !parsed.company.isEmpty {
            contactCompanyName = parsed.company; changed = true
        }
        return changed
    }

    /// True when this item is a payment/membership/ID card (drives the card UI).
    /// The card name is the item's `title`, the PIN reuses `pin`, and photos use
    /// `imageData` (front then back). All defaulted for CloudKit.
    var isCard: Bool = false
    var cardNumber: String = ""
    var cardExpiry: String = ""
    /// Security code printed on the BACK (Visa/Mastercard/Discover, 3 digits).
    var cardCVV: String = ""
    /// Security code printed on the FRONT (American Express CID, 4 digits).
    var cardCVVFront: String = ""
    var cardIssuer: String = ""
    var cardTypeRaw: String = ""
    var cardBarcode: String = ""

    /// True when this item is a login/credential (Codes / Accounts folder,
    /// roadmap 007). The service name is the item's `title`; the free-form
    /// `notes` doubles as the "Notes / 2FA" field (backup/recovery codes). All
    /// defaulted for CloudKit; empty on every other item type.
    var isCodesAccount: Bool = false
    var codeUsername: String = ""
    var codePassword: String = ""
    var codeWebsite: String = ""

    /// True when this item is a Journal entry (roadmap 009). The title/body use
    /// `title`/`notes`; the header image is `imageData.first`. `journalDate` is
    /// the entry's OWN timestamp — the timeline sorts on it (newest first) and
    /// editing an old entry never bumps it, unlike `dateModified`. All defaulted
    /// for CloudKit.
    var isJournal: Bool = false
    var journalDate: Date = Date()

    /// True when this item is an Appointment (roadmap 018). The practice/office
    /// name is the item's `title`; `apptDate` holds date+time; the card photo is
    /// `imageData`; free-form `notes` stays. "Add to Calendar/Reminders" (019)
    /// reads these. All defaulted for CloudKit.
    var isAppointment: Bool = false
    var apptProvider: String = ""
    var apptDate: Date = Date()
    var apptPrep: String = ""
    var apptAddress: String = ""
    var apptPhone: String = ""

    /// True when this item is a Receipt (roadmap 011). Store/merchant is `title`;
    /// line items are a JSON array of {name, price} in `receiptItemsJSON` (a JSON
    /// collection rather than a related model — same additive pattern the CRM log
    /// uses). "Make shopping list" (012/013) mirrors those items 1:1 into a new
    /// Reminders list. All defaulted for CloudKit.
    var isReceipt: Bool = false
    var receiptAddress: String = ""
    var receiptPhone: String = ""
    var receiptDate: Date = Date()
    var receiptItemsJSON: String = ""
    var receiptSubtotal: String = ""
    var receiptTax: String = ""
    var receiptTotal: String = ""
    var receiptPaymentType: String = ""
    var receiptCardLast4: String = ""

    /// User-added custom field values (roadmap 005b), a JSON [customFieldID:value]
    /// map keyed by the folder's CustomFieldDef ids. Additive/defaulted for
    /// CloudKit; empty on items in folders with no custom fields.
    var customValuesJSON: String = ""

    /// Contacts CRM (roadmap 010a/b/c), all on a contact item. `interactionsJSON`
    /// = the running interaction log; `significantDatesJSON` = birthdays/etc that
    /// can push to Calendar; the follow-up fields drive an opt-in overdue nudge.
    /// All JSON collections / defaulted for CloudKit.
    var interactionsJSON: String = ""
    var significantDatesJSON: String = ""
    var followUpEnabled: Bool = false
    var followUpIntervalDays: Int = 30

    var folder: Folder?

    init(title: String, notes: String = "", pin: String = "", folder: Folder? = nil) {
        self.title = title
        self.notes = notes
        self.pin = pin
        self.dateCreated = Date()
        self.dateModified = Date()
        self.folder = folder
    }
}

// MARK: - Photos via the master library (references, not copies)
//
// Every photo an item shows lives once in the master Photos folder; the item holds
// ordered `assetIDs` referencing it. These helpers are the single way surfaces add,
// remove, reorder, and read an item's photos, so the whole app shares one model.
// Legacy items still carrying inline `imageData` migrate lazily the first time they
// are edited (blobs retained, unread, as a backup until the bulk migration).
extension VaultItem {
    /// True when this item reads its photos from master references rather than the
    /// legacy inline blobs.
    var isOnPhotoReferences: Bool { usesPhotoReferences || !assetIDs.isEmpty }

    /// Ordered photo bytes for display, resolved from an in-memory MediaAsset list
    /// (pass a `@Query` of MediaAsset). References when migrated, else legacy blobs.
    func photoData(resolvedFrom media: [MediaAsset]) -> [Data] {
        guard isOnPhotoReferences else { return imageData }
        let byID = Dictionary(media.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return assetIDs.compactMap { byID[$0]?.data }
    }

    /// Move any legacy inline blobs into the master library ONCE and switch this
    /// item to references. The blobs are kept as an unread backup until the bulk
    /// migration, but `usesPhotoReferences` means they're never displayed again.
    func adoptPhotoReferences(in context: ModelContext) {
        guard !usesPhotoReferences else { return }
        if assetIDs.isEmpty, !imageData.isEmpty {
            assetIDs = MasterPhotoLibrary.store(imageData, in: context)
        }
        usesPhotoReferences = true
    }

    /// Store a captured/imported photo once in master and reference it here.
    func appendPhoto(_ data: Data, in context: ModelContext) {
        adoptPhotoReferences(in: context)
        assetIDs.append(MasterPhotoLibrary.store(data, in: context).id)
        dateModified = Date()
    }

    /// Store several photos in order and reference them here.
    func appendPhotos(_ datas: [Data], in context: ModelContext) {
        guard !datas.isEmpty else { return }
        adoptPhotoReferences(in: context)
        assetIDs.append(contentsOf: MasterPhotoLibrary.store(datas, in: context))
        dateModified = Date()
    }

    /// Drop the reference at `index` (the photo stays in the master library and any
    /// other album). Bounds-guarded so a stale row index can never crash.
    func removePhotoReference(at index: Int, in context: ModelContext) {
        adoptPhotoReferences(in: context)
        guard assetIDs.indices.contains(index) else { return }
        assetIDs.remove(at: index)
        dateModified = Date()
    }

    /// Move the photo at `index` to the front so it becomes the header. Bounds-guarded.
    func makePhotoHeader(at index: Int, in context: ModelContext) {
        adoptPhotoReferences(in: context)
        guard assetIDs.indices.contains(index) else { return }
        let id = assetIDs.remove(at: index)
        assetIDs.insert(id, at: 0)
        headerVerticalBias = 0.5
        dateModified = Date()
    }

    /// Replace the header (front) photo with new bytes, adding it if there are none.
    /// The previous header photo stays in the master library (delete-in-master only).
    func setHeaderPhoto(_ data: Data, in context: ModelContext) {
        adoptPhotoReferences(in: context)
        let id = MasterPhotoLibrary.store(data, in: context).id
        if assetIDs.isEmpty { assetIDs.append(id) } else { assetIDs[0] = id }
        headerVerticalBias = 0.5
        dateModified = Date()
    }
}

// MARK: - Notes via the master library (references, not copies)
//
// Michael, 2026-08-20: "notes should work like a vault." So notes are stored the
// way photos are stored — once in the master, referenced from wherever they
// appear — and these helpers are the single way any surface reads or writes them.
//
// Legacy records still carrying their `notes` string migrate lazily the first time
// they are read, exactly like the photo blobs above: the original string is
// retained, unread, as a backup, and `usesNoteReferences` means it is never
// displayed again. Nothing is re-typed and nothing is lost.
extension VaultItem {
    /// True when this record reads its notes from master references rather than
    /// the legacy inline string.
    var isOnNoteReferences: Bool { usesNoteReferences || !noteIDs.isEmpty }

    /// Ordered notes for display, resolved from an in-memory Note list (pass a
    /// `@Query` of Note). Records not yet migrated resolve to nothing here — call
    /// `adoptNoteReferences` first, which every surface does on appear.
    func notes(resolvedFrom pool: [Note]) -> [Note] {
        guard isOnNoteReferences else { return [] }
        let byID = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        return noteIDs.compactMap { byID[$0] }
    }

    /// The words that describe where a note written on this record came from —
    /// "Roberts Wilmer · Medical". Shown on every row of the master list so a note
    /// is never a piece of loose text with no home.
    var noteOriginLabel: String {
        let who = filingName.isEmpty ? (title.isEmpty ? "Untitled" : title) : filingName
        guard let home = folder?.name, !home.isEmpty else { return who }
        return "\(who) · \(home)"
    }

    /// Move this record's legacy note string into the master ONCE and switch to
    /// references. Idempotent, and safe to call on every appear.
    func adoptNoteReferences(in context: ModelContext) {
        guard !usesNoteReferences else { return }
        let who = filingName.isEmpty ? (title.isEmpty ? "Untitled" : title) : filingName

        // 1. The record's own note box.
        let carried = notes.trimmingCharacters(in: .whitespacesAndNewlines)
        if noteIDs.isEmpty, !carried.isEmpty {
            let note = MasterNoteLibrary.store(body: notes,
                                               origin: noteOriginLabel,
                                               originIcon: folder?.iconName ?? "note.text",
                                               in: context)
            noteIDs = [note.id]
        }

        // 2. The jottings buried inside logged interactions — the ones Michael
        // could only reach by opening a contact and scrolling. They become real
        // notes owned by the interaction, so they surface in the master list while
        // staying attached to the thing they were written on.
        interactions = interactions.map { logged in
            var i = logged
            let text = i.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard i.noteID == nil, !text.isEmpty else { return i }
            let note = MasterNoteLibrary.store(body: i.note,
                                               origin: "\(who) · logged \(i.label ?? i.type)",
                                               originIcon: i.iconName ?? "bubble.left",
                                               in: context)
            i.noteID = note.id
            return i
        }

        // 3. And the ones on dated entries.
        significantDates = significantDates.map { dated in
            var d = dated
            let text = d.note.trimmingCharacters(in: .whitespacesAndNewlines)
            guard d.noteID == nil, !text.isEmpty else { return d }
            let note = MasterNoteLibrary.store(body: d.note,
                                               origin: "\(who) · \(d.kind.displayName)",
                                               originIcon: d.kind.iconName,
                                               in: context)
            d.noteID = note.id
            return d
        }

        usesNoteReferences = true
    }

    /// Write a new note on this record and reference it here.
    @discardableResult
    func appendNote(title: String = "", body: String, in context: ModelContext) -> Note {
        adoptNoteReferences(in: context)
        let note = MasterNoteLibrary.store(title: title,
                                           body: body,
                                           origin: noteOriginLabel,
                                           originIcon: folder?.iconName ?? "note.text",
                                           in: context)
        noteIDs.append(note.id)
        dateModified = Date()
        return note
    }

    /// The record's FIRST note — what the Notes area types into, so the sheet still
    /// opens straight into typing (Michael, 2026-08-20: "as it is and does now").
    /// Created on the first keystroke, never before, so an untouched record does not
    /// accumulate empty notes.
    func primaryNote(in context: ModelContext, creatingIfNeeded create: Bool) -> Note? {
        adoptNoteReferences(in: context)
        if let existing = MasterNoteLibrary.notes(for: noteIDs, in: context).first { return existing }
        guard create else { return nil }
        return appendNote(body: "", in: context)
    }

    /// Drop a note from this record. The note itself only dies when nothing points
    /// at it any more — the photo rule, unchanged. Returns true if it was deleted.
    @discardableResult
    func removeNote(_ noteID: UUID, in context: ModelContext) -> Bool {
        let gone = MasterNoteLibrary.removeReference(noteID, from: self, in: context)
        dateModified = Date()
        return gone
    }
}
