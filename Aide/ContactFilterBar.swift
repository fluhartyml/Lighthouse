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

/// The segmented control above a contacts roster.
struct ContactFilterBar: View {
    @Binding var selection: ContactRosterFilter

    var body: some View {
        Picker("Show", selection: $selection) {
            ForEach(ContactRosterFilter.allCases) { f in
                Text(f.rawValue).tag(f)
            }
        }
        .pickerStyle(.segmented)
        .padding(.horizontal)
        .padding(.vertical, 8)
        .background(.bar)
    }
}
