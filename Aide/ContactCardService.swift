//
//  ContactCardService.swift
//  Lighthouse
//
//  Secure contact cards: an item's contact fields stay locked in the vault, but
//  can be (1) SHARED OUT as a standard .vcf vCard via the share sheet, or (2)
//  ADDED to the user's own phone Contacts via the system new-contact screen.
//  iOS/iPadOS only (ContactsUI is UIKit).
//

#if os(iOS)
import SwiftUI
import Contacts
import ContactsUI

/// One displayable line of an imported contact card (icon · label · value).
struct ContactDetailRow: Identifiable {
    let id = UUID()
    let systemImage: String
    let label: String
    let value: String
}

enum ContactCardService {
    /// Build a system contact from the vault item's fields.
    /// - For a PERSON, `name` splits into given/family.
    /// - For a BUSINESS, `name` becomes the organization name (given/family stay
    ///   blank) so Apple Contacts files it as a company — matching how the vault's
    ///   business toggle presents it. `website` maps to a work URL.
    static func makeContact(name: String,
                            phone: String,
                            email: String,
                            address: String,
                            isBusiness: Bool = false,
                            website: String = "") -> CNMutableContact {
        let contact = CNMutableContact()
        if isBusiness {
            contact.organizationName = name
        } else {
            let (given, family) = splitName(name)
            contact.givenName = given
            contact.familyName = family
        }

        if !phone.isEmpty {
            contact.phoneNumbers = [CNLabeledValue(label: CNLabelPhoneNumberMain,
                                                   value: CNPhoneNumber(stringValue: phone))]
        }
        if !email.isEmpty {
            contact.emailAddresses = [CNLabeledValue(label: CNLabelHome, value: email as NSString)]
        }
        if !address.isEmpty {
            let postal = CNMutablePostalAddress()
            postal.street = address
            contact.postalAddresses = [CNLabeledValue(label: isBusiness ? CNLabelWork : CNLabelHome, value: postal)]
        }
        if !website.isEmpty {
            contact.urlAddresses = [CNLabeledValue(label: CNLabelWork, value: website as NSString)]
        }
        return contact
    }

    /// Serialize a contact to a temporary `.vcf` file for the share sheet.
    static func vCardFileURL(for contact: CNContact, name: String) -> URL? {
        guard let data = try? CNContactVCardSerialization.data(with: [contact]) else { return nil }
        return writeVCard(data, name: name)
    }

    /// Write already-serialized vCard TEXT to a temp `.vcf` (verbatim 1:1 export of
    /// a stored imported card — nothing rebuilt, so it round-trips exactly).
    static func vCardFileURL(fromVCard vcard: String, name: String) -> URL? {
        guard let data = vcard.data(using: .utf8) else { return nil }
        return writeVCard(data, name: name)
    }

    private static func writeVCard(_ data: Data, name: String) -> URL? {
        let safe = name.isEmpty ? "Contact" : name.replacingOccurrences(of: "/", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(safe).vcf")
        do { try data.write(to: url); return url } catch { return nil }
    }

    /// Serialize ANY picked contact to vCard text (Apple's exact format). Best-effort:
    /// nil if the contact lacks a key vCard serialization requires.
    static func vCardString(from contact: CNContact) -> String? {
        guard let data = try? CNContactVCardSerialization.data(with: [contact]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Parse stored vCard text back into a CNContact (for display / re-export).
    static func contact(fromVCard vcard: String) -> CNContact? {
        guard let data = vcard.data(using: .utf8),
              let contacts = try? CNContactVCardSerialization.contacts(with: data) else { return nil }
        return contacts.first
    }

    /// Which row of a group deserves the one visible slot.
    ///
    /// Apple Contacts accumulates identifiers for years, so a practice ends up
    /// with a dozen phone numbers: the line you actually dial, plus every SMS
    /// shortcode that ever texted an appointment reminder. Those shortcodes are
    /// kept deliberately — they are what makes a reminder text arrive showing the
    /// practice's name and photo — so nothing is deleted, it is only folded away.
    ///
    /// The label already carries the meaning, which is Michael's own observation
    /// from Apple's label picker: mobile / home / work / school / main / fax / …
    /// So prefer, in order: a `main` label, then `work`, then the most complete
    /// looking value, then simply the first. A pinned value always wins.
    static func preferredIndex(in rows: [ContactDetailRow], pinned: String) -> Int? {
        preferredIndex(labels: rows.map(\.label), values: rows.map(\.value), pinned: pinned)
    }

    /// The same choice, made from raw labels and values.
    ///
    /// IMPORT USES THIS TOO, and that is the whole point. Michael found the two
    /// halves of a card disagreeing (2026-08-20): his doctor's card read `329674`
    /// — an SMS shortcode — in the Phone field, while the full card below it
    /// correctly showed the office line. Import was taking `phoneNumbers.first`,
    /// which is whatever order Apple Contacts happens to hold, while only the
    /// display path knew the rule. One function now, so a card cannot contradict
    /// itself again.
    static func preferredIndex(labels: [String], values: [String], pinned: String) -> Int? {
        guard !values.isEmpty else { return nil }
        let trimmedPin = pinned.trimmingCharacters(in: .whitespaces)
        if !trimmedPin.isEmpty, let i = values.firstIndex(of: trimmedPin) { return i }
        let lowered = labels.map { $0.lowercased() }
        if let i = lowered.firstIndex(of: "main") { return i }
        if let i = lowered.firstIndex(of: "work") { return i }
        // "Most complete looking" = most digits for a phone, longest for anything
        // else. A six-digit shortcode loses to a real ten-digit number.
        let scored = values.enumerated().max { a, b in
            let da = a.element.filter(\.isNumber).count
            let db = b.element.filter(\.isNumber).count
            return da == db ? a.element.count < b.element.count : da < db
        }
        return scored?.offset ?? 0
    }

    /// Split rows into the ones worth showing up front and the ones to fold away.
    /// Only the crowded, repeating kinds get folded — phones and emails. Everything
    /// else (company, title, address, birthday …) always shows.
    static func splitRows(_ rows: [ContactDetailRow],
                          pinnedPhone: String,
                          pinnedEmail: String) -> (shown: [ContactDetailRow], hidden: [ContactDetailRow]) {
        let phoneImage = "phone"
        let mailImage = "envelope"
        var shown: [ContactDetailRow] = []
        var hidden: [ContactDetailRow] = []
        let phones = rows.filter { $0.systemImage == phoneImage }
        let emails = rows.filter { $0.systemImage == mailImage }
        let keepPhone = preferredIndex(in: phones, pinned: pinnedPhone).map { phones[$0].id }
        let keepEmail = preferredIndex(in: emails, pinned: pinnedEmail).map { emails[$0].id }
        for row in rows {
            switch row.systemImage {
            case phoneImage: (row.id == keepPhone ? { shown.append(row) } : { hidden.append(row) })()
            case mailImage:  (row.id == keepEmail ? { shown.append(row) } : { hidden.append(row) })()
            default: shown.append(row)
            }
        }
        return (shown, hidden)
    }

    /// Every human-meaningful field of a stored vCard, ordered for display. Each
    /// property is `isKeyAvailable`-guarded so a key the vCard didn't carry can
    /// never throw. Multi-value fields (all phones/emails/addresses/URLs) are each
    /// listed with their label — the whole point of the 1:1 copy.
    static func detailRows(fromVCard vcard: String) -> [ContactDetailRow] {
        guard let c = contact(fromVCard: vcard) else { return [] }
        var rows: [ContactDetailRow] = []
        func add(_ image: String, _ label: String, _ value: String) {
            let v = value.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !v.isEmpty else { return }
            rows.append(ContactDetailRow(systemImage: image, label: label, value: v))
        }
        if c.isKeyAvailable(CNContactOrganizationNameKey) { add("building.2", "Company", c.organizationName) }
        if c.isKeyAvailable(CNContactJobTitleKey) { add("briefcase", "Title", c.jobTitle) }
        if c.isKeyAvailable(CNContactDepartmentNameKey) { add("person.3", "Department", c.departmentName) }
        if c.isKeyAvailable(CNContactPhoneNumbersKey) {
            for p in c.phoneNumbers { add("phone", readableLabel(p.label, fallback: "phone"), p.value.stringValue) }
        }
        if c.isKeyAvailable(CNContactEmailAddressesKey) {
            for e in c.emailAddresses { add("envelope", readableLabel(e.label, fallback: "email"), e.value as String) }
        }
        if c.isKeyAvailable(CNContactPostalAddressesKey) {
            for a in c.postalAddresses {
                let s = CNPostalAddressFormatter.string(from: a.value, style: .mailingAddress)
                    .replacingOccurrences(of: "\n", with: ", ")
                add("mappin.and.ellipse", readableLabel(a.label, fallback: "address"), s)
            }
        }
        if c.isKeyAvailable(CNContactUrlAddressesKey) {
            for u in c.urlAddresses { add("globe", readableLabel(u.label, fallback: "url"), u.value as String) }
        }
        if c.isKeyAvailable(CNContactSocialProfilesKey) {
            for s in c.socialProfiles {
                add("at", s.value.service ?? readableLabel(s.label, fallback: "social"), s.value.username)
            }
        }
        if c.isKeyAvailable(CNContactInstantMessageAddressesKey) {
            for m in c.instantMessageAddresses {
                add("message", m.value.service ?? readableLabel(m.label, fallback: "message"), m.value.username)
            }
        }
        if c.isKeyAvailable(CNContactBirthdayKey), let b = c.birthday, let d = b.date {
            let f = DateFormatter(); f.dateFormat = (b.year == nil) ? "MMMM d" : "MMMM d, yyyy"
            add("gift", "Birthday", f.string(from: d))
        }
        if c.isKeyAvailable(CNContactDatesKey) {
            for dv in c.dates where dv.value.date != nil {
                let f = DateFormatter(); f.dateStyle = .medium
                add("calendar", readableLabel(dv.label, fallback: "date"), f.string(from: dv.value.date!))
            }
        }
        if c.isKeyAvailable(CNContactNoteKey) { add("note.text", "Note", c.note) }
        return rows
    }

    /// Human-readable label for a CNLabeledValue (e.g. "home", "work", "mobile").
    static func readableLabel(_ label: String?, fallback: String) -> String {
        guard let label, !label.isEmpty else { return fallback }
        return CNLabeledValue<NSString>.localizedString(forLabel: label)
    }

    /// Split "First Last" (or "First Middle Last") into given/family names.
    private static func splitName(_ full: String) -> (given: String, family: String) {
        let parts = full.split(separator: " ").map(String.init)
        guard parts.count > 1 else { return (full, "") }
        return (parts.dropLast().joined(separator: " "), parts.last ?? "")
    }
}

/// Presents the system "New Contact" screen prefilled with the given contact so
/// the user can save it into their own Contacts (handles the permission prompt).
struct AddToContactsView: UIViewControllerRepresentable {
    let contact: CNMutableContact
    var onFinish: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFinish: onFinish) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let controller = CNContactViewController(forNewContact: contact)
        controller.delegate = context.coordinator
        controller.allowsActions = true
        return UINavigationController(rootViewController: controller)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {}

    final class Coordinator: NSObject, CNContactViewControllerDelegate {
        let onFinish: () -> Void
        init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }
        func contactViewController(_ viewController: CNContactViewController,
                                   didCompleteWith contact: CNContact?) {
            onFinish()
        }
    }
}
/// Presents the system contact picker so the user can pull one of their own
/// Apple Contacts INTO the vault. Needs no Contacts permission — the picker runs
/// out of process and hands back only the single contact the user taps.
struct ContactPickerView: UIViewControllerRepresentable {
    /// One contact tapped — fills the edit sheet so it can be reviewed first.
    var onPick: (CNContact) -> Void
    /// Several contacts selected at once — added straight to the folder.
    var onPickMany: ([CNContact]) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onPick: onPick, onPickMany: onPickMany) }

    func makeUIViewController(context: Context) -> CNContactPickerViewController {
        let picker = CNContactPickerViewController()
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: CNContactPickerViewController, context: Context) {}

    /// Michael asked to pick several people at once rather than one at a time
    /// (2026-08-20, and it was in his bug folder as "Select multiple"). Apple hands
    /// this over for free: implementing the PLURAL delegate method is what puts
    /// CNContactPickerViewController into multi-select mode, with its own Done
    /// button. Keeping the singular method too means tapping one person still goes
    /// straight through to the edit sheet, unchanged.
    final class Coordinator: NSObject, CNContactPickerDelegate {
        let onPick: (CNContact) -> Void
        let onPickMany: ([CNContact]) -> Void
        init(onPick: @escaping (CNContact) -> Void, onPickMany: @escaping ([CNContact]) -> Void) {
            self.onPick = onPick
            self.onPickMany = onPickMany
        }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contact: CNContact) {
            onPick(contact)
        }

        func contactPicker(_ picker: CNContactPickerViewController, didSelect contacts: [CNContact]) {
            if contacts.count == 1, let only = contacts.first { onPick(only) }
            else { onPickMany(contacts) }
        }
    }
}

// ShareActivityView (UIActivityViewController wrapper) already lives in
// ImageViewerView.swift — reused here for the vCard share sheet.
#endif
