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
//  ALL is kept as a third choice. He asked for two views; dropping "all" would
//  make a folder holding both kinds unviewable whole, which is what he has today.
//
//  A separate struct rather than inline view code, for the reason ContactFieldRow
//  documents: inlining grows ItemListView's generic type, and that is what took
//  the contact card down this morning.
//

import SwiftUI

/// Which slice of a contacts folder to show.
enum ContactRosterFilter: String, CaseIterable, Identifiable {
    case all = "All"
    case people = "People"
    case businesses = "Businesses"

    var id: String { rawValue }

    /// Whether a card belongs in this slice, judged by the same filing key that
    /// decides its title and its place in the alphabet.
    func matches(_ item: VaultItem) -> Bool {
        switch self {
        case .all: return true
        case .people: return !item.isBusinessContact
        case .businesses: return item.isBusinessContact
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
