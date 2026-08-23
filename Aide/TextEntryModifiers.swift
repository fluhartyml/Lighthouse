//
//  TextEntryModifiers.swift
//  Lighthouse
//
//  Cross-platform spellings for the text-entry modifiers that only exist on iOS.
//
//  WHY A HELPER RATHER THAN `#if os(iOS)` AT EACH SITE: the Shell Citadel port brought
//  in a settings form with eight of these, sitting inside a SwiftUI view builder. Eight
//  conditionals inside a builder is where a stray brace hides, and every future field
//  would add another. One helper puts the platform difference in exactly one place and
//  leaves the form reading like a form.
//
//  `textInputAutocapitalization` and `keyboardType` are UIKit-backed and simply do not
//  exist on macOS. `autocorrectionDisabled` does exist on both, so it stays outside the
//  conditional rather than being needlessly hidden from the Mac.
//

import SwiftUI

/// What kind of characters a field expects. Chooses an iOS keyboard; ignored on macOS,
/// where a hardware keyboard is whatever it is.
enum PlainEntryKind {
    case text
    case url
    case number
}

extension View {

    /// A field that does not try to be clever: no capitalisation, no autocorrect, and on
    /// iOS a keyboard suited to what is being typed. A hostname, a username and a tmux
    /// session name are all things where a helpful capital letter is simply wrong.
    @ViewBuilder
    func plainEntry(_ kind: PlainEntryKind = .text) -> some View {
        #if os(iOS)
        self
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            .keyboardType(keyboardType(for: kind))
        #else
        self
            .autocorrectionDisabled()
        #endif
    }

    #if os(iOS)
    private func keyboardType(for kind: PlainEntryKind) -> UIKeyboardType {
        switch kind {
        case .text:   .asciiCapable
        case .url:    .URL
        case .number: .numberPad
        }
    }
    #endif
}
