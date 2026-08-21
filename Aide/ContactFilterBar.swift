//
//  ContactFilterBar.swift
//  Lighthouse
//
//  Michael, 2026-08-20: "can we have it list person and business segregated?
//  maybe have a busines view and a person view and wou can quickly toggle or
//  swipe between views?"
//
//  It follows directly from what he locked the day before: the Person/Business
//  toggle is a FILING key, not a claim about what someone is. Once the roster is
//  filed by that key, filtering on it is just reading the roster two ways.
//
//  TAP, NOT SWIPE — and that is his own rule protecting him. Contact rows carry
//  swipe-to-delete (`.onDelete`), so a horizontal swipe to change views would
//  fight it on every row. An accidental delete is the worst outcome this app can
//  produce, so the gesture that risks it does not get added.
//
//  BOTH is kept as a third choice, in the middle. He asked for two views; dropping
//  it would make a folder holding both kinds unviewable whole, which is what he
//
//  A separate struct rather than inline view code, for the reason ContactFieldRow
//  documents: inlining grows ItemListView's generic type, and that is what took
//  the contact card down this morning.
//

import SwiftUI

/// Which slice of a contacts folder to show.
enum ContactRosterFilter: String, CaseIterable, Identifiable {
    // Michael's order, and it is the right one: Person · Both · Business. The
    // combined view sits in the MIDDLE, so moving left or right goes to one side
    // or the other and the segmented control reads like what it does.
    //
    // The words are the card's own toggle words, not new ones. "Person" and
    // "Business" already mean something specific in this app — which name a card
    // files under — so the roster filter borrows that vocabulary rather than
    // inventing "People"/"Businesses" alongside it.
    case person = "Person"
    case both = "Both"
    case business = "Business"

    var id: String { rawValue }

    /// Whether a card belongs in this slice, judged by the same filing key that
    /// decides its title and its place in the alphabet.
    func matches(_ item: VaultItem) -> Bool {
        switch self {
        case .both: return true
        case .person: return !item.isBusinessContact
        case .business: return item.isBusinessContact
        }
    }
}

/// The bar above a contacts folder: record navigation, then the filter.
///
/// Michael's sketch, 2026-08-21 — `‹ (person)(both)(business) ›` spanning BOTH
/// the roster and the card, with the roster kept beside the card in a nested
/// sidebar rather than being covered by it.
///
/// **The arrows live here for a structural reason, not a cosmetic one.** They used
/// to be built in a different view from the filter, so they could not see it, and
/// pressing › walked straight past the filter into the unfiltered roster — the bug
/// he found. On one bar they read one piece of state and cannot disagree.
///
/// The arrows are macOS-only: iPhone pages by swipe and that stays unchanged (his
/// call). Passing no closures renders the bar without them.
struct ContactFilterBar: View {
    @Binding var selection: ContactRosterFilter
    var onPrevious: (() -> Void)? = nil
    var onNext: (() -> Void)? = nil
    var canGoPrevious = false
    var canGoNext = false

    var body: some View {
        HStack(spacing: 12) {
            if let onPrevious {
                Button(action: onPrevious) { Image(systemName: "chevron.left") }
                    .disabled(!canGoPrevious)
                    .help("Previous contact in this list")
            }

            Picker("Show", selection: $selection) {
                ForEach(ContactRosterFilter.allCases) { f in
                    Text(f.rawValue).tag(f)
                }
            }
            .pickerStyle(.segmented)
            // The label is for VoiceOver, not for the eye. macOS draws a Picker's
            // label beside a segmented control (iOS does not), so "Show" was sitting
            // in the bar next to the segments — Michael, 2026-08-21: *"<show person
            // both business > is a bug."* Hiding it keeps the accessible name and
            // leaves the control looking like the segmented control in Messages.
            .labelsHidden()

            if let onNext {
                Button(action: onNext) { Image(systemName: "chevron.right") }
                    .disabled(!canGoNext)
                    .help("Next contact in this list")
            }
        }
        .buttonStyle(.borderless)
        .font(.system(size: 18))
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
