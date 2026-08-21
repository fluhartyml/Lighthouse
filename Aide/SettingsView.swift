//
//  SettingsView.swift
//  Lighthouse
//
//  App preferences. First control is the global auto-lock timeout for protected
//  folders. Reaching this screen is itself gated behind a Face ID challenge
//  (handled by the caller), since it governs the vault's security.
//

import SwiftUI

/// A Form section footer that is allowed to WRAP.
///
/// Michael, 2026-08-21, looking at Settings on the Mac: all three footers were
/// clipped to a single line and trailed off in an ellipsis — *"Protected folders
/// re-lock this long after…"*. The text was there; the layout simply refused it
/// vertical room. `fixedSize(horizontal: false, vertical: true)` tells the footer it
/// may grow downward instead of truncating.
///
/// It had been wrong for a while and nobody minded, because the two older footers
/// only elaborated on controls that already read clearly. It started to MATTER the
/// moment the security footer became the only place explaining what "Stay unlocked
/// while Lighthouse is open" actually does — an explanation nobody could finish.
///
/// **A named struct, not a `-> some View` helper.** Three call sites is not
/// twenty-six, but the rule earned on 2026-08-20 does not have a size exemption: an
/// opaque return inlines its whole nested type at every call site, and that is what
/// grew ItemDetailView past what the Swift runtime could instantiate and killed the
/// contact card at runtime after thirteen clean compiles.
private struct WrappingFooter: View {
    let text: String

    var body: some View {
        Text(text)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct SettingsView: View {
    @AppStorage("autoLockMinutes") private var autoLockMinutes = 5
    // Off by default = discreet reminders: a notification banner reveals no vault
    // content unless the user explicitly permits it (shared-computer privacy —
    // nothing escapes the enclave onto a shared screen without an explicit choice).
    @AppStorage("reminderShowsDetails") private var reminderShowsDetails = false
    /// Mac only, off by default. See AutoLockPolicy.
    @AppStorage(AutoLockPolicy.macStayUnlockedKey) private var macStayUnlocked = false
    @Environment(VaultLock.self) private var vaultLock
    @Environment(\.dismiss) private var dismiss

    /// The Mac-only "stay unlocked" control. Behind a property rather than an
    /// inline `#if` in the Form: platform work lives behind a member, never
    /// interleaved with shared view code. That rule was written after four
    /// separate `#if os(iOS)` misses in two days.
    @ViewBuilder private var macStayUnlockedToggle: some View {
        #if os(macOS)
        Toggle("Stay unlocked while Lighthouse is open", isOn: $macStayUnlocked)
        #else
        EmptyView()
        #endif
    }

    private var securityFooter: String {
        let base = "Protected folders re-lock this long after you unlock them, and you'll be returned to the folder list. \"Never\" keeps them unlocked until the app is closed or sent to the background."
        #if os(macOS)
        return base + "\n\nStay unlocked: you're asked once when Lighthouse opens and not again until you close it — the timeout above is ignored. This is set on this Mac only; your iPhone is unaffected. Quitting Lighthouse still requires a new unlock, and your Mac's own screen lock still applies."
        #else
        return base
        #endif
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Auto-lock after", selection: $autoLockMinutes) {
                        Text("Never").tag(0)
                        Text("1 minute").tag(1)
                        Text("5 minutes").tag(5)
                        Text("15 minutes").tag(15)
                        Text("30 minutes").tag(30)
                        Text("1 hour").tag(60)
                    }

                    Stepper(value: $autoLockMinutes, in: 0...240) {
                        Text(autoLockMinutes == 0
                             ? "Custom: Never"
                             : "Custom: \(autoLockMinutes) min")
                    }
                    macStayUnlockedToggle
                } header: {
                    Text("Security")
                } footer: {
                    WrappingFooter(text: securityFooter)
                }

                Section {
                    NavigationLink {
                        QuickTagsEditorView()
                    } label: {
                        Label("Quick interaction tags", systemImage: "bolt.badge.clock")
                    }
                } header: {
                    Text("Contacts")
                } footer: {
                    WrappingFooter(text: "Customize the one-tap buttons (Called, Texted, Emailed, Met…) in a contact's Interactions log — add your own, change icons, or reorder.")
                }

                Section {
                    Toggle("Show details in reminders", isOn: $reminderShowsDetails)
                } header: {
                    Text("Notifications")
                } footer: {
                    WrappingFooter(text: "Off (recommended on a shared computer): a significant-date reminder shows only \"Lighthouse reminder\" on the screen — open the app to see what it's for. On: the reminder shows the name and date on the notification, which anyone using this computer could see.")
                }
            }
            // Apply the new timeout to any countdown already running, so lowering
            // it (e.g. to "Never") cancels the stale timer instead of letting the
            // old duration fire later. No-op while the vault is locked.
            .onChange(of: autoLockMinutes) { _, newValue in
                vaultLock.reschedule(forMinutes: AutoLockPolicy.effectiveMinutes(
                    setting: newValue, macStayUnlocked: macStayUnlocked))
            }
            // Flipping the Mac toggle has to take effect on the countdown already
            // running, not at the next unlock — same reason the timeout picker does.
            .onChange(of: macStayUnlocked) { _, _ in
                vaultLock.reschedule(forMinutes: AutoLockPolicy.effectiveMinutes(
                    setting: autoLockMinutes, macStayUnlocked: macStayUnlocked))
            }
            .resizingNavigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
