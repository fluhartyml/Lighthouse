//
//  InfoButton.swift
//  Lighthouse
//
//  ⛔ THE EXPLANATIONS LIVE BEHIND AN (i) NOW — his instruction, 2026-09-14:
//  "the long text needs to be hidden in an (i) so does all of the other text paragraphs"
//
//  ─────────────────────────────────────────────────────────────────────────────
//  WHY, BEYOND HIM SAYING SO. Every one of those paragraphs was written to be read
//  ONCE — what a Tailscale address is, where Remote Login lives, what claiming the
//  window size costs. After that reading they are furniture, and on a phone they were
//  expensive furniture: the Advanced footer alone ran longer than the section it
//  explained, so the two controls it described were pushed off the screen by their own
//  description.
//
//  ⚠️ HIDDEN, NOT DELETED. The text is the record of decisions he made and reasons he
//  was given — deleting it would cost the answer to a question he has not asked yet.
//  An (i) keeps it one tap away and out of the way.
//
//  A popover rather than a sheet: `presentationCompactAdaptation(.popover)` stops iOS
//  promoting it to a full-height card on the phone. A paragraph does not deserve a
//  screen, and a full sheet would hide the very control it describes.
//  ─────────────────────────────────────────────────────────────────────────────
//

import SwiftUI

/// The (i) itself. Sized for a thumb, per his standing complaint that the controls in
/// this app were "too small for fingrs".
struct InfoButton: View {

    let text: String

    @State private var showing = false

    var body: some View {
        Button { showing = true } label: {
            Image(systemName: "info.circle")
                .font(.system(size: 20))
        }
        // ⛔ .borderless, or the row this sits in swallows the tap — the same trap the
        // copy button on a connection card hit.
        .buttonStyle(.borderless)
        .accessibilityLabel("More information")
        .popover(isPresented: $showing) {
            ScrollView {
                Text(text)
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(16)
            }
            // ⛔ NO FIXED HEIGHT. It was 260 and the Advanced text ran past it, cutting
            // off mid-sentence at "so a bug" with nothing on screen saying it scrolled.
            // A popover that silently hides its own ending is worse than a long one.
            .frame(idealWidth: 320)
            .presentationCompactAdaptation(.popover)
        }
    }
}

/// A section header with its explanation folded into an (i) on the right.
///
/// ⚠️ The title keeps the Form's own styling — only the button is added — so the
/// sections still read as a standard iOS form rather than as something custom.
struct InfoSectionHeader: View {

    let title: String
    let info: String

    init(_ title: String, info: String) {
        self.title = title
        self.info = info
    }

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            InfoButton(text: info)
        }
    }
}
