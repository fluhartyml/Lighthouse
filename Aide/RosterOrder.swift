//
//  RosterOrder.swift
//  Lighthouse
//
//  THE one place a folder's records get ordered and filtered.
//
//  Both the roster you look at and the ‹ › navigation read from here. They used
//  to keep their own copies, and they drifted — which is exactly how Michael
//  found this on 2026-08-21:
//
//    "i have the business filter on … i pressed > the bug was the filter wasnt
//     still active so the person listed next in the contacts was displayed."
//
//  Two separate defects were living in `ContentView.orderedSiblings(of:)`:
//    1. It applied NO filter at all — not Person/Business, not the search text.
//       Its own comment admitted it: "paging walks the whole folder."
//    2. It sorted contacts by `dateModified`, while the list sorts them
//       ALPHABETICALLY by `filingName`. So the arrows did not merely include the
//       wrong records, they visited them in a different ORDER than the list —
//       and the function's doc comment claimed it matched. That stopped being
//       true when contacts got their own sort and nobody came back to it.
//
//  Same shape as the contact phone number that disagreed between import and
//  display: two paths, one rule, only one of them updated. The fix is not to
//  patch the second copy. It is to delete it, which is this file.
//

import Foundation

enum RosterOrder {

    /// A folder's records, sorted and filtered exactly as the roster shows them.
    ///
    /// - Parameters:
    ///   - contactFilter: only consulted for a `.contacts` folder — Person/Business
    ///     is the filing key, so it is only meaningful where cards have one.
    ///   - searchText: empty means no search. Passed in rather than read from a
    ///     global so callers can ask for "the list as displayed" or "the list
    ///     ignoring search" without this function growing a mode flag.
    static func items(in folder: Folder,
                      contactFilter: ContactRosterFilter,
                      searchText: String) -> [VaultItem] {
        let source = folder.items ?? []

        // Journal sorts by each entry's OWN date+time (newest first) so editing an
        // old entry never bumps it. A contacts folder is a roster, so it reads
        // alphabetically under whichever name the card files by. Everything else
        // sorts by last-modified.
        let sorted: [VaultItem]
        switch folder.template {
        case .journal:
            sorted = source.sorted { $0.journalDate > $1.journalDate }
        case .contacts:
            sorted = source.sorted {
                $0.filingName.localizedCaseInsensitiveCompare($1.filingName) == .orderedAscending
            }
        default:
            sorted = source.sorted { $0.dateModified > $1.dateModified }
        }

        var shown = sorted
        if folder.template == .contacts {
            shown = shown.filter { contactFilter.matches($0) }
        }
        guard !searchText.isEmpty else { return shown }
        return shown.filter {
            $0.title.localizedCaseInsensitiveContains(searchText) ||
            $0.notes.localizedCaseInsensitiveContains(searchText)
        }
    }
}
