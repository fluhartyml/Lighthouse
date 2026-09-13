//
//  TerminalRoomView.swift
//  Lighthouse
//
//  The terminal room. A window onto the Mac's tmux session, with a keyboard.
//
//  Michael, 2026-09-12: "instead of doing the dumb terminal on shell citadel, we can
//  add it in the lighthouse. so we can play around with it and not mess with shell
//  citadel till it works."
//
//  And on what it has to do, 2026-09-13: "i stll want to type like i can on this
//  terminal. i can type while your text is being echoed to the screen when i hit enter
//  it sends but looks like its in a cueue till you read it."
//
//  THAT SENTENCE IS THE DESIGN. The draft field is LOCAL and always live — typing into
//  it is never blocked by output arriving, because they are not the same thing. Text
//  goes to the Mac only on Return, and what happens to it after that is Claude's
//  business, not this view's. It looks queued because it IS queued, on the far side.
//
//  ⚠️ NO LOCAL ECHO. Typed text is not appended to the screen here — the far side
//  echoes it back itself, and doing both is how every character arrives twice. That
//  doubling is not hypothetical: the voice channel did exactly this on 2026-09-12 when
//  two readers watched one file, and it read as the app "saying everything twice".
//
//  ⚠️ THIS SHOWS RAW BYTES. Escape sequences appear as visible junk until something
//  interprets them. Left deliberately visible rather than filtered: the first question
//  is whether the connection is real, and hiding the escapes would hide the answer.
//

import SwiftUI

struct TerminalRoomView: View {

    @State private var terminal = DumbTerminal()
    @State private var draft = ""
    @State private var showingSettings = false
    @State private var profile = ConnectionProfile()
    @State private var password = ""

    /// The profile is not secret and lives in UserDefaults. The password never does —
    /// it goes to the keychain through CredentialStore.
    @AppStorage("connectionProfile") private var storedProfile = Data()

    @FocusState private var draftFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            screenView
            Divider()
            composer
        }
        .navigationTitle(profile.name.isEmpty ? "Terminal" : profile.name)
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button(terminal.state.isLive ? "Disconnect" : "Connect") {
                        toggleConnection()
                    }
                    Button("Connection Settings…") { showingSettings = true }
                    Divider()
                    // The two keys a terminal is useless without and a phone keyboard
                    // has no way to send.
                    Button("Send Escape") { terminal.sendRaw("\u{1B}") }
                    Button("Send Control-C") { terminal.sendRaw("\u{03}") }
                } label: {
                    Label(statusLabel, systemImage: statusSymbol)
                }
            }
        }
        .sheet(isPresented: $showingSettings) {
            NavigationStack {
                ConnectionSettingsView(profile: $profile, password: $password)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") {
                                saveProfile()
                                showingSettings = false
                            }
                        }
                    }
            }
        }
        .onAppear(perform: loadProfile)
    }

    // MARK: - The screen

    private var screenView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(terminal.screen.isEmpty ? placeholder : terminal.screen)
                    .font(.system(.caption, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .foregroundStyle(terminal.screen.isEmpty ? .secondary : .primary)
                    .id("screen")
            }
            // Follow the tail as it grows. Tied to the character count rather than the
            // string so an unchanged screen does not re-scroll while he is reading.
            .onChange(of: terminal.screen.count) {
                withAnimation(.linear(duration: 0.1)) {
                    proxy.scrollTo("screen", anchor: .bottom)
                }
            }
        }
        .background(Color(white: 0.06))
        .foregroundStyle(Color.green)
    }

    private var placeholder: String {
        switch terminal.state {
        case .idle:        return "Not connected.\n\nUse the menu to connect."
        case .connecting:  return "Connecting…"
        case .live:        return "Connected. Waiting for output…"
        case .failed(let why): return "Failed:\n\n\(why)"
        }
    }

    // MARK: - The composer

    /// Always enabled while live, never gated on output arriving. Typing and receiving
    /// are independent — that is the behaviour he asked for by name.
    private var composer: some View {
        HStack(spacing: 8) {
            TextField("Type here", text: $draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(.body, design: .monospaced))
                .lineLimit(1...4)
                .focused($draftFocused)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                #endif
                .autocorrectionDisabled()
                .onSubmit(sendDraft)
                .submitLabel(.send)

            Button("Send", action: sendDraft)
                .buttonStyle(.borderedProminent)
                .disabled(!terminal.state.isLive)
        }
        .padding(8)
    }

    private func sendDraft() {
        let line = draft
        guard !line.isEmpty else { return }
        terminal.send(line)
        // Cleared immediately so the next thought can be typed while the last one is
        // still being read on the other end.
        draft = ""
        draftFocused = true
    }

    // MARK: - Status

    private var statusLabel: String {
        switch terminal.state {
        case .idle:       return "Connect"
        case .connecting: return "Connecting"
        case .live:       return "Live"
        case .failed:     return "Failed"
        }
    }

    private var statusSymbol: String {
        switch terminal.state {
        case .idle:       return "bolt.slash"
        case .connecting: return "bolt.badge.clock"
        case .live:       return "bolt.fill"
        case .failed:     return "exclamationmark.triangle"
        }
    }

    private func toggleConnection() {
        if terminal.state.isLive {
            terminal.disconnect()
        } else {
            Task { await terminal.connect(to: profile) }
        }
    }

    // MARK: - Profile

    private func loadProfile() {
        if let decoded = try? JSONDecoder().decode(ConnectionProfile.self, from: storedProfile) {
            profile = decoded
        }
        password = CredentialStore.password(for: profile) ?? ""
    }

    private func saveProfile() {
        if let data = try? JSONEncoder().encode(profile) { storedProfile = data }
        if !password.isEmpty { _ = CredentialStore.save(password: password, for: profile) }
    }
}
