//
//  ConnectionSettingsView.swift
//  Lighthouse
//
//  Ported from Shell Citadel's SettingsView, 2026-08-23. RENAMED because Lighthouse
//  already has a SettingsView of its own — and the new name is the better one anyway:
//  this screen is about reaching a Mac, not about the app's settings.
//
//
//  Simple by default, Advanced behind a disclosure.
//
//  The ordering is the argument: a customer with one Mac should be able to fill in
//  three fields and connect. Everything tmux-shaped is hidden until they choose
//  Attach, because a setting you cannot use is just a question you cannot answer.
//

import SwiftUI

struct ConnectionSettingsView: View {
    @Binding var profile: ConnectionProfile
    @Binding var password: String
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Name") {
                        TextField("My Mac", text: $profile.name)
                            .multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Address") {
                        TextField("mac.local or 100.x.y.z", text: $profile.host)
                            .multilineTextAlignment(.trailing)
                            .plainEntry(.url)
                    }
                    LabeledContent("Port") {
                        TextField("22", value: $profile.port, format: .number.grouping(.never))
                            .multilineTextAlignment(.trailing)
                            .plainEntry(.number)
                    }
                } header: {
                    InfoSectionHeader("The Mac", info: "A name on your network, a Tailscale address, or an IP — SSH treats them the same, so nothing changes when you leave the house.")
                }

                Section {
                    // .textContentType is what makes iOS offer AutoFill from the
                    // Passwords app. Michael's point, and a better answer than syncing
                    // anything ourselves: the credential is already saved on his
                    // devices, so the OS can fill it and this app stores nothing new.
                    LabeledContent("User name") {
                        TextField("your macOS account", text: $profile.username)
                            .multilineTextAlignment(.trailing)
                            .plainEntry()
                            .textContentType(.username)
                    }
                    LabeledContent("Password") {
                        SecureField("required", text: $password)
                            .multilineTextAlignment(.trailing)
                            .textContentType(.password)
                    }
                } header: {
                    InfoSectionHeader("Sign in", info: "Tap the password field to fill it from Passwords. It is kept in this device's Keychain — never in iCloud, never in a backup. Turn on Remote Login on the Mac, in System Settings → General → Sharing.")
                }

                Section {
                    LabeledContent("Start in") {
                        TextField("home folder", text: $profile.startingDirectory)
                            .multilineTextAlignment(.trailing)
                            .plainEntry()
                    }
                } header: {
                    InfoSectionHeader("Starting folder", info: "Where commands begin. Leave it empty for your home folder. Changing folder with cd works from there, and is remembered between commands.")
                }

                Section("Mode") {
                    Picker("Mode", selection: $profile.mode) {
                        ForEach(ConnectionMode.allCases, id: \.self) { mode in
                            Text(mode.title).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)

                    Text(profile.mode.explanation)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }

                if profile.mode == .attach {
                    Section {
                        LabeledContent("Session") {
                            TextField("MB Claude", text: $profile.tmuxSession)
                                .multilineTextAlignment(.trailing)
                                .plainEntry()
                        }
                        Toggle("Stamp messages", isOn: $profile.stampMessages)
                        Toggle("Claim window size", isOn: $profile.claimWindowSize)
                    } header: {
                        // The "Spoken text" field lived here until 2026-09-13. Removed
                        // at his word — "i dont want the spoken text out.txt dumber
                        // terminal only." The voice channel is Shell Citadel's job; this
                        // room is a terminal and nothing else.
                        //
                        // ⛔ THIS IS THE PARAGRAPH HE NAMED: "the long text needs to be
                        // hidden in an (i)". It ran longer than the section it explained,
                        // so the two toggles were pushed off screen by their own footnote.
                        InfoSectionHeader("Advanced", info: "Claiming the window size makes tmux follow this phone instead of the smallest attached screen — which shrinks the Mac window you are sitting at. Stamping prefixes what you send with the time, “LH”, and this build number — so a bug reported from the phone already names the build that produced it. Run `tmux ls` on the Mac to see session names. They were renamed on 2026-09-13 — the MacBook is “MB Claude” and the Mac mini is “LabA Claude”, because two machines both answering to “claude” meant an attach could not tell you which one you had reached.")
                    }
                }
            }
            .navigationTitle("Connection")
            #if os(iOS)
            // iOS-only API. The Mac titles its own sheet.
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(!profile.isComplete)
                }
            }
        }
    }
}

#Preview {
    @Previewable @State var profile = ConnectionProfile()
    @Previewable @State var password = ""
    return ConnectionSettingsView(profile: $profile, password: $password)
}
