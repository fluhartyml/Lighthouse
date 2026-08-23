//
//  TerminalView.swift
//  Lighthouse
//
//  Ported from Shell Citadel, 2026-08-23. The transcript is the front door of the
//  apartment, not a developer tool bolted onto a memory aid — see PORT-SHELL-CITADEL.md.
//
//  Two changes for the Mac, and nothing else: the toolbar placements and the inline
//  title are iOS-only API, so they are compiled per platform. Every comment below is
//  kept verbatim; most of them record a bug that only real hardware found.
//
//
//  The face. Typed input first, on purpose: voice layered on top of an unproven
//  transport is untestable, so the typed path proves the spine and the microphone
//  bolts on afterwards.
//
//  This is a CONVERSATION VIEW WEARING TERMINAL CLOTHES, and the clothes are the
//  right choice because that is the room the work already happens in. What it shows
//  is the transcript — what you said and what came back — not the terminal's output
//  stream. Spinners and redraws never reach here.
//

import SwiftUI

struct TerminalView: View {
    @State private var lines: [TranscriptLine] = []
    @State private var draft = ""
    @State private var showingAbout = false
    @State private var showingSettings = false
    @State private var isBusy = false

    @State private var profile = ConnectionProfile()
    @State private var password = ""
    @State private var session = SSHSession()
    @State private var connected = false
    /// Shown in the composer so it is always obvious where a command will run —
    /// the one piece of state a fresh-shell-per-command design would otherwise hide.
    @State private var workingDirectory = ""

    /// Lines THIS device sent, waiting to be seen coming back off the voice file.
    /// The echo added 2026-08-23 means every device sees every message — including
    /// the one that typed it. Rather than delay his own text until it round-trips,
    /// it is shown instantly and the returning copy is dropped here, so the device
    /// he typed on feels unchanged and the others gain the message.
    @State private var pendingOwnEchoes: [String] = []

    /// The vault's auto-lock, and how long it waits. Terminal typing counts as
    /// activity — Michael's call, 2026-08-23, after the lock fired underneath him
    /// mid-conversation: the vault only watched vault interaction, so five minutes
    /// in the terminal looked identical to five minutes of nothing.
    @Environment(VaultLock.self) private var vaultLock
    @AppStorage("autoLockMinutes") private var autoLockMinutes = 5

    /// A reconnect is in flight. Without this the header said "Not connected" and
    /// nothing else while it was actively reconnecting — reporting a STATE where it
    /// should have said what was HAPPENING. Same fault as the raw SSH error code.
    @State private var isReconnecting = false

    @AppStorage("connectionProfile") private var storedProfile = Data()
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                transcript
                Divider()
                composer
            }
            .navigationTitle(profile.name.isEmpty ? "Terminal" : profile.name)
            #if os(iOS)
            // Inline title display is iOS-only API; the Mac has no equivalent and
            // needs none.
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { toolbarContent }
            .sheet(isPresented: $showingAbout) { AboutView() }
            .sheet(isPresented: $showingSettings, onDismiss: persistProfile) {
                ConnectionSettingsView(profile: $profile, password: $password)
            }
            .task { restoreProfile() }
            // Typing in the room keeps the vault awake.
            .onChange(of: draft) { _, newValue in
                guard !newValue.isEmpty else { return }
                vaultLock.reschedule(forMinutes: autoLockMinutes)
            }
            .onChange(of: scenePhase) { _, phase in
                // iOS suspends a backgrounded app within seconds, so the SSH connection
                // does not survive a trip to another app or a locked screen. The tmux
                // session on the Mac does — that is the whole point of attach mode — so
                // coming back should just pick the conversation up.
                guard phase == .active, !connected, !isBusy,
                      profile.isComplete, !password.isEmpty else { return }
                isReconnecting = true
                connect()
            }
        }
    }

    // MARK: - Chrome

    // `.topBarLeading` / `.topBarTrailing` do not exist on macOS. `.navigation` and
    // `.primaryAction` are the cross-platform spellings and land in the same places on
    // iOS, so this is a rename rather than a second layout.
    private var terminalLeading: ToolbarItemPlacement {
        #if os(macOS)
        .navigation
        #else
        .topBarLeading
        #endif
    }

    private var terminalTrailing: ToolbarItemPlacement {
        #if os(macOS)
        .primaryAction
        #else
        .topBarTrailing
        #endif
    }

    /// Three states, not two. "Not connected" while a reconnect is running is
    /// technically true and practically a lie — it reads as broken when it is working.
    private var connectionLabel: String {
        if connected { return "Connected" }
        if isReconnecting { return "Reconnecting…" }
        return "Not connected"
    }

    @ToolbarContentBuilder
    private var toolbarContent: some ToolbarContent {
        ToolbarItem(placement: terminalLeading) {
            Button {
                showingSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .accessibilityLabel("Connection settings")
        }
        ToolbarItem(placement: .principal) {
            // The prompt is a connection state, not a `$`. A terminal that is only a
            // costume can say something useful in that spot instead.
            Label(connectionLabel,
                  systemImage: connected ? "bolt.horizontal.circle.fill" : "bolt.horizontal.circle")
                .font(.caption)
                .foregroundStyle(connected ? .green : (isReconnecting ? .orange : .secondary))
                .labelStyle(.titleAndIcon)
        }
        ToolbarItem(placement: terminalTrailing) {
            Button {
                showingAbout = true
            } label: {
                Image(systemName: "info.circle")
            }
            .accessibilityLabel("About Shell Citadel")
        }
    }

    private var transcript: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(lines) { line in
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(line.prompt)
                                .font(.system(.callout, design: .monospaced))
                                .foregroundStyle(.secondary)
                            Text(line.text)
                                .textSelection(.enabled)
                                .foregroundStyle(line.source == .system ? .secondary : .primary)
                                // Output keeps its columns; prose gets to be readable.
                                .font(line.isOutput
                                      ? .system(.callout, design: .monospaced)
                                      : .system(.callout))
                            Spacer(minLength: 0)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .id(line.id)
                    }
                }
                .padding(.horizontal)
                .padding(.vertical, 12)
            }
            // A HARD top edge, not the default soft one. Michael, 2026-08-23, from a
            // screenshot: his own line was sitting behind the translucent bar and the
            // settings button, half readable. The soft glass edge is right for content
            // you glance at — it hints that there is more above. This transcript is the
            // RECORD he goes back to and re-reads, and a line he cannot read is a line he
            // has lost. `.hard` gives the bar a real edge so nothing bleeds through it.
            // (`scrollEdgeEffectStyle` is iOS 26+; the app's floor is 27, so no guard.)
            .scrollEdgeEffectStyle(.hard, for: .top)
            .onChange(of: lines.count) {
                if let last = lines.last {
                    withAnimation { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
        }
    }

    private var composer: some View {
        HStack(spacing: 10) {
            Text(promptLabel)
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            // A UIKit field, not a TextField: SwiftUI cannot switch off smart
            // punctuation, and a keyboard that turns two spaces into ". " or "--"
            // into an em dash corrupts commands. See CommandField.
            CommandField(text: $draft,
                         placeholder: connected ? "Say something" : "Connect first",
                         // NOT disabled while busy: disabling a UITextField makes iOS
                         // resign first responder, which drops the keyboard after every
                         // single command and never brings it back. Michael hit this the
                         // moment he tried to hold a conversation from the phone. The
                         // send is guarded instead.
                         isEnabled: connected,
                         strict: profile.mode == .direct,
                         onSubmit: send)
                .frame(maxWidth: .infinity)
                .frame(height: 30)

            if isBusy {
                ProgressView()
            } else if connected {
                Button(action: send) {
                    Image(systemName: "arrow.up.circle.fill").font(.title2)
                }
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel("Send")
            } else {
                Button("Connect", action: connect)
                    .disabled(!profile.isComplete || password.isEmpty || isBusy)
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
    }

    /// The last path component, so a deep path does not eat the composer.
    private var promptLabel: String {
        guard connected, !workingDirectory.isEmpty else { return ">" }
        let name = (workingDirectory as NSString).lastPathComponent
        return "\(name) >"
    }

    // MARK: - Actions

    private func connect() {
        isBusy = true
        let profile = profile
        let password = password
        Task {
            do {
                try await session.connect(to: profile.destination, password: password)
                CredentialStore.save(password: password, for: profile)
                await session.setWorkingDirectory(profile.startingDirectory)
                connected = true
                append(.system, "Connected to \(profile.host) as \(profile.username).")

                if await session.trustedOnFirstUse {
                    // Said out loud rather than passed over: the first connection to a
                    // host is the one moment this app cannot verify anything.
                    append(.system, "First time connecting to this machine — its key has been remembered. If it ever changes, the connection will be refused.")
                }
                if profile.mode == .attach { startVoiceChannel() }
            } catch {
                append(.system, Diagnosis.sentence(for: error, while: .connecting))
            }
            isBusy = false
            // Cleared on BOTH paths — a failed reconnect that leaves the header
            // saying "Reconnecting…" forever is worse than the state it replaced.
            isReconnecting = false
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !isBusy else { return }
        draft = ""
        append(.you, text, isOutput: profile.mode == .direct)
        isBusy = true

        Task {
            do {
                switch profile.mode {
                case .direct:
                    // The answer comes straight back and is ordinary text.
                    let output = try await session.runTrackingDirectory(text)
                    workingDirectory = await session.workingDirectory
                    if output.isEmpty {
                        append(.system, "(no output)")
                    } else {
                        for line in output.split(separator: "\n", omittingEmptySubsequences: false) {
                            append(.claude, String(line), isOutput: true)
                        }
                    }
                case .attach:
                    // Nothing comes back here — the reply arrives on the voice channel,
                    // whenever the session gets round to answering.
                    vaultLock.reschedule(forMinutes: autoLockMinutes)
                    // Register BEFORE sending — see SSHSession.stamped(_:). The echo
                    // can arrive back while `send` is still awaiting.
                    let stamped = SSHSession.stamped(text)
                    pendingOwnEchoes.append(stamped)
                    try await session.send(stamped: stamped)
                    // Never let this grow without bound if an echo goes missing.
                    if pendingOwnEchoes.count > 32 { pendingOwnEchoes.removeFirst() }
                }
            } catch {
                append(.system, Diagnosis.sentence(for: error, while: .sending))
                // The connection is gone. Say so, and put the Connect button back.
                // Michael went out of wifi range: the error appeared, the header still
                // read "Connected", the composer still accepted text, and the only way
                // back was to quit and relaunch the app.
                await session.markDisconnected()
                connected = false
                append(.system, "Disconnected. Tap Connect to try again.")
            }
            isBusy = false
        }
    }

    /// Attach mode only: sentences appear as the session writes them — and, since
    /// 2026-08-23, the ones written while this phone was away arrive first.
    ///
    /// THE PASSIVE QUEUE. Michael locks his phone by habit before pocketing it, which
    /// backgrounds the app and kills the connection. Nothing on the Mac stops — that is
    /// what tmux is for — but the channel used to resume at the END of the file, so
    /// every sentence written during the lock was skipped, permanently and silently.
    /// The file kept all of it the whole time. See [[VoiceMark]].
    private func startVoiceChannel() {
        Task {
            let destination = profile.destination
            do {
                var mark = VoiceMark.offset(for: destination)
                let size = (try? await session.voiceFileSize()) ?? 0

                // The file got SMALLER than where this phone had read to, so it was
                // emptied, rotated or replaced. The old offset now points into the
                // middle of different content; keeping it would silently skip real
                // lines, which is the exact failure this whole change exists to remove.
                if mark > size {
                    VoiceMark.clear(for: destination)
                    mark = 0
                    append(.system, "The replies file was replaced on the Mac — starting fresh.")
                }

                let missed = max(0, size - mark)
                let lines = try await session.voiceLines(startingAtByte: mark)

                // Said out loud, because this channel failed SILENTLY once: the
                // path never resolved, nothing arrived, and nothing complained.
                // A channel that is listening should say so, so that silence
                // afterwards means "nothing was written" and not "it is broken".
                append(.system, "Listening for replies on \(profile.voicePath).")
                if mark > 0 && missed > 0 {
                    // Without this the catch-up reads as Claude suddenly talking to
                    // itself. Saying where the boundary is costs one line.
                    append(.system, "You were away — catching up on what you missed.")
                }

                var caughtUp = !(mark > 0 && missed > 0)
                for try await chunk in lines {
                    // Our own echo coming back — already on screen, don't say it twice.
                    if let i = pendingOwnEchoes.firstIndex(of: chunk.text) {
                        pendingOwnEchoes.remove(at: i)
                        VoiceMark.set(chunk.offsetAfter, for: destination)
                        continue
                    }
                    // A line from ANOTHER device is his, not Claude's, and is shown
                    // as his so the transcript doesn't attribute his words to me.
                    append(chunk.text.hasPrefix("[") ? .you : .claude, chunk.text)
                    VoiceMark.set(chunk.offsetAfter, for: destination)
                    if !caughtUp && chunk.offsetAfter >= size {
                        caughtUp = true
                        append(.system, "Caught up. Anything below this is live.")
                    }
                }
                append(.system, "Voice channel closed.")
            } catch {
                append(.system, Diagnosis.sentence(for: error, while: .listening))
                await session.markDisconnected()
                connected = false
            }
        }
    }

    private func append(_ source: TranscriptLine.Source, _ text: String, isOutput: Bool = false) {
        lines.append(.init(source, text, isOutput: isOutput))
    }

    // MARK: - Persistence
    //
    // The profile is not secret and lives in UserDefaults. The password never does —
    // it goes to the Keychain via CredentialStore.

    private func restoreProfile() {
        if let decoded = try? JSONDecoder().decode(ConnectionProfile.self, from: storedProfile) {
            profile = decoded
            password = CredentialStore.password(for: decoded) ?? ""
        }
        if lines.isEmpty {
            append(.system, profile.isComplete
                   ? "Ready. Connect to \(profile.host)."
                   : "No Mac set up yet — open Connection settings to add one.")
        }
    }

    private func persistProfile() {
        if let encoded = try? JSONEncoder().encode(profile) { storedProfile = encoded }
        if !password.isEmpty { CredentialStore.save(password: password, for: profile) }
    }
}

#Preview {
    TerminalView()
}
