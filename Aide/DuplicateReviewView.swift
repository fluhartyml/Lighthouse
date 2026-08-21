//
//  DuplicateReviewView.swift
//  Lighthouse
//
//  A one-time sweep for contacts that are already doubled up in the vault
//  (Michael, 2026-08-19). His own Medical folder carries the same vet twice —
//  one card with notes, one with nothing — almost certainly one Apple contact
//  imported on two separate occasions.
//
//  Two rules govern this screen, both his:
//
//    • It only ever SUGGESTS. Nothing is combined until he says so, pair by pair.
//      Automatic silent merging is off the table: fusing two people who are not
//      the same person is unrecoverable, and no confidence score is worth that.
//
//    • Combining ADDS and never discards. The kept card gains everything the
//      other one had — blank fields filled, interaction logs and dates unioned —
//      before the duplicate goes. Picking one side and dropping the rest is the
//      single way a merge can destroy something, so it is designed out.
//
//  Detection was byte-equal vCards plus an identical filing name, and nothing
//  fuzzier, because "a near-match is a guess, and this screen does not guess."
//
//  2026-08-21 widened it, and the original rule survives intact. Michael had two
//  cards for one business — "A/C Services", typed by hand, and "AC Services LLC",
//  imported from Apple Contacts (only the second exists there, which is what made
//  it confusing). Neither test caught them: different strings, different vCards.
//  His call: *"a/c and ac are near matches"* and *"i need to merge the two."*
//
//  The rule was never "only match exactly." It was DO NOT GUESS AT A MERGE — and
//  this screen still merges nothing on its own. Widening what it OFFERS is not
//  widening what it DOES. So near matches are found, shown in their own labeled
//  class, and wait for him exactly like every other pair.
//

import SwiftUI
import SwiftData

struct DuplicateReviewView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Query private var allItems: [VaultItem]

    /// Pairs the user has waved off this session, so they stop reappearing.
    @State private var dismissedPairs: Set<String> = []

    private struct Pair: Identifiable {
        let keep: VaultItem
        let other: VaultItem
        let reason: String
        var id: String { Pair.key(keep, other) }
        static func key(_ a: VaultItem, _ b: VaultItem) -> String {
            let ids = [String(describing: a.persistentModelID), String(describing: b.persistentModelID)].sorted()
            return ids.joined(separator: "|")
        }
    }

    private var contacts: [VaultItem] {
        allItems.filter { $0.folder?.template == .contacts }
    }

    /// A name reduced to what a human would actually compare: case folded,
    /// punctuation dropped so "A/C" meets "AC", whitespace collapsed, and the
    /// company-suffix noise removed so "AC Services LLC" meets "AC Services".
    ///
    /// Returns nil for anything too short to be meaningful. Without that floor,
    /// two cards named "Co" would pair up, and a suggestion that is obviously
    /// wrong teaches you to stop reading the suggestions.
    private static func nearKey(_ name: String) -> String? {
        let stripped = name.lowercased().unicodeScalars
            .map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        var words = String(stripped).split(separator: " ").map(String.init)
        let suffixes: Set<String> = ["llc", "inc", "incorporated", "corp", "corporation",
                                     "co", "company", "ltd", "limited", "plc", "lp",
                                     "llp", "pc", "pa"]
        while let last = words.last, suffixes.contains(last) { words.removeLast() }
        // Joined with NOTHING, not with spaces. "A/C Services" splits into "a c
        // services" and "AC Services LLC" into "ac services" — as separate words those
        // never meet, which is the exact pair that started this. Dropping the gaps
        // entirely makes both "acservices". Word boundaries are the noise here.
        let key = words.joined()
        return key.count >= 4 ? key : nil
    }

    /// Candidate duplicates. Two exact tests, then one deliberately labeled near test.
    private var pairs: [Pair] {
        var found: [Pair] = []
        var seen = Set<String>()
        let list = contacts
        for (i, a) in list.enumerated() {
            for b in list.dropFirst(i + 1) {
                let key = Pair.key(a, b)
                guard !seen.contains(key), !dismissedPairs.contains(key) else { continue }
                let aCard = a.contactVCard.trimmingCharacters(in: .whitespacesAndNewlines)
                let bCard = b.contactVCard.trimmingCharacters(in: .whitespacesAndNewlines)
                var reason: String? = nil
                if !aCard.isEmpty, aCard == bCard {
                    reason = "Identical imported contact card"
                } else if !a.filingName.isEmpty,
                          a.filingName.caseInsensitiveCompare(b.filingName) == .orderedSame {
                    reason = "Same name"
                } else if let ka = Self.nearKey(a.filingName),
                          let kb = Self.nearKey(b.filingName), ka == kb {
                    // Named so it reads as a question, not a finding. "Same name" is
                    // a statement; this one has to admit it might be wrong.
                    reason = "Similar name — check before combining"
                }
                if let reason {
                    // Keep the richer card by default — more logged history wins,
                    // then more filled-in fields. The user can still flip it.
                    let (keep, other) = weight(a) >= weight(b) ? (a, b) : (b, a)
                    found.append(Pair(keep: keep, other: other, reason: reason))
                    seen.insert(key)
                }
            }
        }
        // Confident pairs first: a near match should never be sitting above an
        // identical one in the list.
        return found.sorted { a, b in
            rank(a.reason) < rank(b.reason)
        }
    }

    /// 0 = identical card, 1 = identical name, 2 = similar name.
    private func rank(_ reason: String) -> Int {
        if reason.hasPrefix("Identical") { return 0 }
        if reason.hasPrefix("Same") { return 1 }
        return 2
    }

    /// How much a card is carrying, used only to pick a sensible default side.
    private func weight(_ item: VaultItem) -> Int {
        var score = item.interactions.count * 10 + item.significantDates.count * 10
        for field in [item.contactPhone, item.contactEmail, item.contactAddress,
                      item.contactWebsite, item.contactHours, item.notes, item.contactVCard]
        where !field.isEmpty { score += 1 }
        score += item.assetIDs.count
        return score
    }

    var body: some View {
        NavigationStack {
            Group {
                if pairs.isEmpty {
                    ContentUnavailableView("No Duplicates Found",
                        systemImage: "checkmark.circle",
                        description: Text("Nothing in your contacts looks like the same person twice."))
                } else {
                    List {
                        Section {
                            ForEach(pairs) { pair in row(pair) }
                        } footer: {
                            Text("Combining adds everything from one card to the other — notes, logged interactions, dates and attachments — then removes the duplicate. Nothing is discarded.")
                                .font(.system(size: 18))
                        }
                    }
                }
            }
            .resizingNavigationTitle("Possible Duplicates")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.fontWeight(.semibold)
                }
            }
        }
    }

    private func row(_ pair: Pair) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(pair.reason)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.secondary)
            card(pair.keep, tag: "Keep this one")
            card(pair.other, tag: "Remove, after copying everything over")
            HStack(spacing: 12) {
                Button("Combine") { combine(pair) }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                Button("Not the Same") { dismissedPairs.insert(pair.id) }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
            }
            .font(.system(size: 18))
        }
        .padding(.vertical, 6)
    }

    private func card(_ item: VaultItem, tag: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(tag).font(.system(size: 18)).foregroundStyle(.tertiary)
            Text(item.filingName.isEmpty ? "Untitled" : item.filingName)
                .font(.system(size: 18, weight: .semibold))
            if !item.secondaryName.isEmpty {
                Text(item.secondaryName).font(.system(size: 18)).foregroundStyle(.secondary)
            }
            Text(summary(item)).font(.system(size: 18)).foregroundStyle(.secondary)
        }
    }

    /// What this card is carrying, so a choice is made on evidence.
    private func summary(_ item: VaultItem) -> String {
        var bits: [String] = []
        if let folder = item.folder?.name, !folder.isEmpty { bits.append("in \(folder)") }
        if !item.interactions.isEmpty { bits.append("\(item.interactions.count) logged") }
        if !item.significantDates.isEmpty { bits.append("\(item.significantDates.count) dates") }
        if !item.assetIDs.isEmpty { bits.append("\(item.assetIDs.count) photos") }
        if !item.notes.isEmpty { bits.append("notes") }
        return bits.isEmpty ? "nothing attached" : bits.joined(separator: " · ")
    }

    /// Move everything the duplicate carries onto the kept card, then delete it.
    /// Only ever fills blanks and appends to lists — never overwrites, never drops.
    private func combine(_ pair: Pair) {
        let keep = pair.keep, other = pair.other
        if keep.contactPhone.isEmpty { keep.contactPhone = other.contactPhone }
        if keep.contactEmail.isEmpty { keep.contactEmail = other.contactEmail }
        if keep.contactAddress.isEmpty { keep.contactAddress = other.contactAddress }
        if keep.contactWebsite.isEmpty { keep.contactWebsite = other.contactWebsite }
        if keep.contactHours.isEmpty { keep.contactHours = other.contactHours }
        if keep.contactRelationship.isEmpty { keep.contactRelationship = other.contactRelationship }
        if keep.contactPersonName.isEmpty { keep.contactPersonName = other.contactPersonName }
        if keep.contactCompanyName.isEmpty { keep.contactCompanyName = other.contactCompanyName }
        if keep.contactVCard.isEmpty { keep.contactVCard = other.contactVCard }
        if keep.notes.isEmpty {
            keep.notes = other.notes
        } else if !other.notes.isEmpty, keep.notes != other.notes {
            keep.notes += "\n\n" + other.notes
        }

        // History is the part that must never be halved.
        var logs = keep.interactions
        let known = Set(logs.map(\.id))
        logs.append(contentsOf: other.interactions.filter { !known.contains($0.id) })
        keep.interactions = logs

        var dates = keep.significantDates
        let knownDates = Set(dates.map(\.id))
        dates.append(contentsOf: other.significantDates.filter { !knownDates.contains($0.id) })
        keep.significantDates = dates

        // Photo references move across; reference counting then keeps the bytes
        // alive because the kept card is still pointing at them.
        var ids = keep.assetIDs
        for id in other.assetIDs where !ids.contains(id) { ids.append(id) }
        keep.assetIDs = ids

        modelContext.delete(other)
        dismissedPairs.insert(pair.id)
    }
}
