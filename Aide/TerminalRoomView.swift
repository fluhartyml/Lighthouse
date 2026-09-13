//
//  TerminalRoomView.swift
//  Lighthouse
//
//  The terminal room. A window onto a Mac's tmux session, with a keyboard.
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
    @State private var store = ConnectionProfileStore()
    @State private var draft = ""
    @State private var showingConnections = false
    @State private var showingAppearance = false

    /// Font, kept per device rather than per connection — it is about his eyes, not
    /// about which machine he reached. His ask, 2026-09-13: "i also want to change the
    /// font and font sizes with a slider or number input like with SC."
    @AppStorage("terminalFontSize") private var fontSize: Double = 11
    @AppStorage("terminalFontName") private var fontName: String = TerminalFont.systemMono.rawValue

    @FocusState private var draftFocused: Bool

    private var font: Font {
        (TerminalFont(rawValue: fontName) ?? .systemMono).font(size: fontSize)
    }

    var body: some View {
        VStack(spacing: 0) {
            screenView
            Divider()
            composer
        }
        .navigationTitle(store.selected?.name ?? "Terminal")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Menu {
                    Button(terminal.state.isLive ? "Disconnect" : "Connect") {
                        toggleConnection()
                    }

                    // Switching machines is the point of having more than one saved, so
                    // it sits in the menu rather than behind the settings sheet.
                    if store.profiles.count > 1 {
                        Picker("Machine", selection: $store.selectedID) {
                            ForEach(store.profiles) { p in
                                Text(p.name.isEmpty ? "Untitled" : p.name).tag(Optional(p.id))
                            }
                        }
                        .disabled(terminal.state.isLive)
                    }

                    Button("Connections…") { showingConnections = true }
                    Button("Text Size…") { showingAppearance = true }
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
        // ⚠️ NO "Done" BUTTON ADDED AROUND THESE. Each sheet's own view carries one, and
        // wrapping it in a second put TWO side by side on his phone — caught on a
        // screenshot, 2026-09-13 10:35.
        .sheet(isPresented: $showingConnections) {
            NavigationStack { ConnectionsListView(store: store) }
        }
        .sheet(isPresented: $showingAppearance) {
            NavigationStack {
                TerminalAppearanceView(fontSize: $fontSize, fontName: $fontName)
            }
            .presentationDetents([.medium])
        }
    }

    // MARK: - The screen

    private var screenView: some View {
        ScrollViewReader { proxy in
            ScrollView {
                Text(terminal.screen.isEmpty ? placeholder : terminal.screen)
                    .font(font)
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
        case .idle:
            return store.selected?.isComplete == true
                ? "Not connected.\n\nUse the menu to connect."
                : "No machine set up yet.\n\nMenu → Connections."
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
                .font(font)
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
        } else if let profile = store.selected {
            Task { await terminal.connect(to: profile) }
        }
    }
}

// MARK: - Appearance

/// The monospaced faces that are actually present on iOS.
///
/// Deliberately short. SF Mono cannot be asked for by name on iOS, but
/// `.system(design: .monospaced)` gives it, so that is the default entry. Menlo and
/// Courier New ship with the OS. Naming a font that is not installed does not error —
/// it silently substitutes, which would look like the setting doing nothing.
enum TerminalFont: String, CaseIterable, Identifiable {
    case systemMono = "System Mono"
    case menlo      = "Menlo"
    case courier    = "Courier New"

    var id: String { rawValue }

    func font(size: Double) -> Font {
        switch self {
        case .systemMono: return .system(size: size, design: .monospaced)
        case .menlo:      return .custom("Menlo", fixedSize: size)
        case .courier:    return .custom("Courier New", fixedSize: size)
        }
    }
}

/// Font face and size. Both a slider and a number, because he asked for "a slider or
/// number input" — the slider is for finding it, the stepper for landing on it.
///
/// `fixedSize` on the custom fonts is deliberate: these must NOT scale with Dynamic
/// Type, or the size he picks here is not the size he gets.
struct TerminalAppearanceView: View {

    @Binding var fontSize: Double
    @Binding var fontName: String
    @Environment(\.dismiss) private var dismiss

    private var selection: TerminalFont {
        TerminalFont(rawValue: fontName) ?? .systemMono
    }

    var body: some View {
        Form {
            Section("Font") {
                Picker("Face", selection: $fontName) {
                    ForEach(TerminalFont.allCases) { f in
                        Text(f.rawValue).tag(f.rawValue)
                    }
                }
            }

            Section("Size") {
                HStack {
                    Slider(value: $fontSize, in: 7...28, step: 0.5)
                    Stepper(value: $fontSize, in: 7...28, step: 0.5) {
                        Text(String(format: "%.1f", fontSize))
                            .monospacedDigit()
                            .frame(minWidth: 42, alignment: .trailing)
                    }
                    .labelsHidden()
                    Text(String(format: "%.1f", fontSize))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }

            Section("Preview") {
                // A real 80-column ruler, because the only question that matters is
                // how much of a terminal line fits before it wraps.
                Text("0123456789012345678901234567890123456789"
                     + "0123456789012345678901234567890123456789")
                    .font(selection.font(size: fontSize))
                    .foregroundStyle(Color.green)
                    .padding(6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(white: 0.06))
            }
        }
        .navigationTitle("Text Size")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .toolbar {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
            }
        }
    }
}
