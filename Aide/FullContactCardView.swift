//
//  FullContactCardView.swift
//  Lighthouse
//
//  Extracted from ItemDetailView 2026-08-20, same reason as ContactFieldRow:
//  as a computed `some View` on ItemDetailView this whole tree — a ForEach of
//  HStack/VStack rows, a conditional caret Button, and five stacked modifiers —
//  was inlined into the detail view's own type. Read the header of
//  ContactFieldRow.swift for the device backtrace that made this necessary.
//

#if os(iOS)
import SwiftUI
import SwiftData

/// The complete imported Apple Contacts card — every phone, email and address
/// with its label, plus birthday, job, company and URLs — rendered read-only
/// from the stored vCard. Only appears for contacts pulled in from Apple
/// Contacts.
///
/// One phone and one email show up front; the rest fold away behind a caret
/// (Michael, 2026-08-19). Nothing is discarded: the SMS shortcodes and no-reply
/// addresses are doing caller-ID work — they make the right contact photo appear
/// when those services text him — so they are kept, hidden, and never
/// auto-cleaned. The card still exports back identically.
struct FullContactCardView: View {
    @Bindable var item: VaultItem

    /// Whether the folded-away identifiers are showing.
    @State private var showAllRows = false

    var body: some View {
        let allRows = item.contactVCard.isEmpty ? [] : ContactCardService.detailRows(fromVCard: item.contactVCard)
        let split = ContactCardService.splitRows(allRows,
                                                 pinnedPhone: item.contactPreferredPhone,
                                                 pinnedEmail: item.contactPreferredEmail)
        let rows = showAllRows ? split.shown + split.hidden : split.shown
        if !allRows.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("Full contact card")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                ForEach(rows) { row in
                    ContactDetailRowView(row: row)
                        .contextMenu { promoteButton(for: row) }
                }
                if !split.hidden.isEmpty {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { showAllRows.toggle() }
                    } label: {
                        Label(showAllRows
                                ? "Hide the other \(split.hidden.count)"
                                : "Show \(split.hidden.count) more",
                              systemImage: showAllRows ? "chevron.up" : "chevron.down")
                            .font(.system(size: 17, weight: .medium))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tint)
                    .padding(.top, 2)
                }
                Text("Imported from Apple Contacts — every field preserved, and it exports back identically.")
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                    .padding(.top, 2)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .padding(.top, 4)
        }
    }

    /// Promote a folded-away identifier to the one shown up front.
    ///
    /// Michael asked the obvious real-world question (2026-08-20): if the app
    /// picked the wrong number, how does he fix it? The preference rule guesses
    /// well but it is still a guess, and his own card proves it can be wrong.
    /// Choosing here pins the value AND writes it to the card's own Phone/Email
    /// field, so the two halves stay in agreement rather than drifting apart —
    /// which was the bug that started this.
    @ViewBuilder
    private func promoteButton(for row: ContactDetailRow) -> some View {
        switch row.systemImage {
        case "phone":
            if item.contactPreferredPhone != row.value {
                Button {
                    item.contactPreferredPhone = row.value
                    item.contactPhone = row.value
                    item.dateModified = Date()
                } label: {
                    Label("Use as the main number", systemImage: "phone.badge.checkmark")
                }
            }
        case "envelope":
            if item.contactPreferredEmail != row.value {
                Button {
                    item.contactPreferredEmail = row.value
                    item.contactEmail = row.value
                    item.dateModified = Date()
                } label: {
                    Label("Use as the main email", systemImage: "envelope.badge")
                }
            }
        default:
            EmptyView()
        }
    }
}

/// One read-only line of the imported card: icon, label, value.
private struct ContactDetailRowView: View {
    let row: ContactDetailRow

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: row.systemImage)
                .font(.system(size: 15))
                .foregroundStyle(.secondary)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(row.label)
                    .font(.system(size: 15))
                    .foregroundStyle(.secondary)
                Text(row.value)
                    .font(.system(size: 19))
                    .textSelection(.enabled)
            }
            Spacer(minLength: 0)
        }
    }
}
#endif
