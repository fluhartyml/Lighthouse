//
//  ContactFieldRow.swift
//  Lighthouse
//
//  Extracted from ItemDetailView 2026-08-20 to cut the detail view's generic
//  nesting depth.
//
//  WHY THIS IS A STRUCT AND NOT A @ViewBuilder FUNC
//  ------------------------------------------------
//  A `private func contactField(...) -> some View` inlines its ENTIRE nested
//  type into whatever view calls it. ItemDetailView called it 26 times, so the
//  view's type carried 26 copies of a deep `_ConditionalContent<HStack<TupleView
//  <...>>, EmptyView>` tree. Together with the body's ~25 stacked modifiers that
//  pushed the type past what the Swift runtime can decode: opening a contact card
//  on device ran `swift_getTypeByMangledName` ~30 levels deep through
//  decodeMangledType/decodeGenericArgs and hit the stack guard page —
//  EXC_BAD_ACCESS (code=2). It compiled clean every time because the compiler had
//  already deferred to lazy, mangled-name instantiation precisely BECAUSE the type
//  was so large. Confirmed against a device backtrace 2026-08-20, not inferred.
//
//  A struct is a nominal type: the caller's type now names `ContactFieldRow` and
//  stops there, so each call site costs one level instead of many.
//

import SwiftUI

/// One labelled, editable field row on a record — the shared row used by the
/// contact, card, appointment, receipt and codes sections.
///
/// An empty field is only worth screen space while you are editing (Michael,
/// 2026-08-19): reading a card hides the empty rows so it reads clean, and Edit
/// brings them all back so there is somewhere to type.
struct ContactFieldRow: View {
    let label: String
    @Binding var text: String
    let systemImage: String
    let isEditing: Bool

    var body: some View {
        if isEditing || !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            HStack(spacing: 10) {
                Image(systemName: systemImage)
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 22)
                TextField(label, text: $text)
                    .font(.system(size: 20))
                    .textFieldStyle(.plain)
                    #if os(iOS)
                    .textContentType(Self.contentType(for: label))
                    .keyboardType(Self.keyboardType(for: label))
                    .autocorrectionDisabled(label != "Address")
                    .textInputAutocapitalization(label == "Email" || label == "Website" ? .never : .words)
                    #endif
            }
            .padding(10)
            .background(.ultraThinMaterial)
            .clipShape(RoundedRectangle(cornerRadius: 10))
        }
    }

    #if os(iOS)
    private static func contentType(for label: String) -> UITextContentType? {
        switch label {
        case "Phone": return .telephoneNumber
        case "Email": return .emailAddress
        case "Address": return .fullStreetAddress
        default: return nil
        }
    }

    private static func keyboardType(for label: String) -> UIKeyboardType {
        switch label {
        case "Phone": return .phonePad
        case "Email": return .emailAddress
        default: return .default
        }
    }
    #endif
}
