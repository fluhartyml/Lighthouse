//
//  DumbTerminal.swift
//  Lighthouse
//
//  A REAL terminal. Not a file tail, not a transcript view, not a reconstruction.
//
//  Michael, 2026-09-13: "text is from the ssh to the lighthouse terminal only no text
//  files direct tunnel from the tmux session to the lighthouse terminal so it sees all
//  text on the terminal screen including claude thinking, i dont want you to fake it i
//  want it to be a 100% terminal connection."
//
//  ─────────────────────────────────────────────────────────────────────────────
//  WHY THE OLD CODE COULD NEVER HAVE DONE THIS
//
//  The SSH stack removed on 2026-09-12 talked to the Mac with `executeCommandStream`
//  — command execution. It runs a command, collects its output, ends. There is no
//  terminal on the far side, so there is nothing for `tmux attach` to attach TO: it
//  fails with "open terminal failed: not a terminal". We saw that exact error this
//  morning running the mini's launcher over plain ssh.
//
//  A PTY is the difference. `withPTY` asks the server for a pseudo-terminal, which is
//  what makes the far side behave like a screen: tmux attaches, programs redraw,
//  cursor movement and Claude's own thinking indicator arrive as they happen. That is
//  the "100% terminal connection" and there is no shortcut to it.
//  ─────────────────────────────────────────────────────────────────────────────
//
//  ⚠️ ATTACHING RESIZES HIS MAC, AND THAT IS LEFT ALONE ON PURPOSE. A normal attach
//  makes this phone a full tmux client, and tmux sizes a window to the SMALLEST
//  attached client — so his Mac window snaps to phone width when this connects. An
//  earlier draft set `window-size latest` on the session to stop it. Removed at his
//  word, 2026-09-13: "screen sixe does not matter yet." Changing an option on HIS
//  running session is a decision he did not ask for, and the attach should be nothing
//  but an attach until he says otherwise.
//
//  ⚠️ THE STREAM GOES TO AN EMULATOR, NOT TO A STRING. It was appended to a plain
//  String for exactly one build — long enough to prove the connection was real, and to
//  let him see `[38;5;246m` and `[20;1H` arriving with his own eyes. He named it:
//  "i think this is called emulation." `TerminalEmulator` now consumes the stream and
//  keeps a grid of cells, which is what a terminal actually is.
//

import Foundation
import SwiftUI
import Citadel
import NIOCore
import NIOSSH

@MainActor
@Observable
final class DumbTerminal {

    enum State: Equatable {
        case idle
        case connecting
        case live
        case failed(String)

        var isLive: Bool { self == .live }
    }

    private(set) var state: State = .idle

    /// The screen itself. A grid with a cursor, fed by the parser.
    ///
    /// ⛔ NO TRANSCRIPT AND NO CAP. The previous build accumulated a String and trimmed
    /// it at 200 KB. A real terminal has neither: the far side owns the history and
    /// redraws on demand, so keeping a second copy here would fight the redraw instead
    /// of extending it — and tmux's own scrollback is the thing that already works.
    let emulator = TerminalEmulator()

    /// How many characters have actually arrived from the far side.
    ///
    /// Exists because "the screen is blank" has three different causes that look
    /// identical on a phone: not connected, connected but no bytes, or bytes arriving
    /// and not being drawn. A counter tells them apart in one glance and costs nothing.
    private(set) var charsReceived = 0

    /// The last thing that went wrong, kept after the state moves on.
    private(set) var lastNote = ""

    /// The tail of the RAW stream, escapes and all.
    ///
    /// ⚠️ A FALLBACK, NOT A FEATURE, AND IT IS ALSO THE INSTRUMENT. Three builds have
    /// now shipped a black screen while the counter said tens of thousands of characters
    /// were arriving, and each fix was reasoned rather than measured. Keeping the last
    /// few thousand characters costs nothing and settles it from one screenshot: if the
    /// grid is empty the view shows THIS instead, so the screen is never blank again and
    /// whichever half is broken announces itself.
    private(set) var rawTail = ""

    /// ⛔ THE PHONE'S OWN COPY OF THE TEXT — his specification, 2026-09-14. Filled from
    /// the same bytes the emulator sees, with every escape code stripped. Nothing about
    /// it reaches the far side.
    let ascii = AsciiTextBuffer()

    private static let rawTailLimit = 4_000

    /// Copied from the profile at connect time so a send never reaches for a view's
    /// state. Changing the toggle takes effect on the next connection, which is the
    /// same rule Shell Citadel follows.
    private var stampMessages = false
    private var claimWindowSize = false

    /// The grid the phone wants, remembered so the attach command can pin tmux to it.
    /// Set before connecting; the attach happens inside the PTY closure and cannot go
    /// measure the screen for itself.
    private var wantCols = 0
    private var wantRows = 0

    /// Kept so a re-pin after a resize knows which session to talk to.
    private var tmuxSession = ""

    private var client: SSHClient?
    private var writer: TTYStdinWriter?
    private var pump: Task<Void, Never>?

    // MARK: - Connecting

    /// Open the PTY and attach to the tmux session.
    ///
    /// `authenticationMethod` is password-based because that is what `CredentialStore`
    /// already holds for this profile — key material on the phone is a separate
    /// decision and not one to make silently here.
    func connect(to profile: ConnectionProfile) async {
        guard profile.isComplete else {
            state = .failed("The connection profile is incomplete — host and username are required.")
            return
        }
        guard let password = CredentialStore.password(for: profile) else {
            state = .failed("No password saved for \(profile.name). Add it in connection settings.")
            return
        }

        state = .connecting
        emulator.reset()
        charsReceived = 0
        rawTail = ""
        ascii.reset()
        lastNote = ""

        let destination = profile.destination
        stampMessages = profile.stampMessages
        claimWindowSize = profile.claimWindowSize
        tmuxSession = destination.tmuxSession

        do {
            let client = try await SSHClient.connect(
                host: destination.host,
                port: destination.port,
                authenticationMethod: .passwordBased(username: destination.username,
                                                     password: password),
                // Trust is delegated to HostKeyTrust, which is where the decision and
                // its record belong. Deciding it inline here would bury a security
                // choice in a view model.
                hostKeyValidator: .custom(HostKeyTrust(host: destination.host)),
                reconnect: .never
            )
            self.client = client

            // 80x24 is a starting point only; the far side is resized by tmux the
            // moment we attach, and `window-size latest` decides whose size wins.
            let request = SSHChannelRequestEvent.PseudoTerminalRequest(
                wantReply: true,
                term: "xterm-256color",
                terminalCharacterWidth: 80,
                terminalRowHeight: 24,
                terminalPixelWidth: 0,
                terminalPixelHeight: 0,
                terminalModes: .init([:])
            )

            pump = Task { [weak self] in
                await self?.runPTY(client: client,
                                   request: request,
                                   session: destination.tmuxSession)
            }
        } catch {
            state = .failed(Self.describe(error))
            lastNote = Self.describe(error)
        }
    }

    /// Hold the PTY open and pour everything it says into `screen`.
    ///
    /// The closure passed to `withPTY` must not return until the session is over —
    /// returning closes the channel — so the `for try await` loop IS the session.
    private func runPTY(client: SSHClient,
                        request: SSHChannelRequestEvent.PseudoTerminalRequest,
                        session: String) async {
        do {
            try await client.withPTY(request) { inbound, outbound in
                await MainActor.run {
                    self.writer = outbound
                    self.state = .live
                }

                // Sent as keystrokes into the login shell rather than as an exec
                // command, because we are already inside the terminal — this is a
                // person typing, which is the whole point.
                //
                // Nothing but the attach unless he has explicitly claimed the size.
                // `window-size latest` is sent BEFORE attaching — set afterwards it would
                // already have shrunk his Mac to phone width once.
                let target = Self.shellQuoted(session)
                let claim = await MainActor.run { self.claimWindowSize }
                let want = await MainActor.run { (self.wantCols, self.wantRows) }

                // ⛔ `manual` + an explicit resize, NOT `window-size latest`.
                //
                // `latest` makes tmux follow whichever client was last ACTIVE, so typing
                // on the Mac handed it 81x20 and typing on the phone handed it 33x29 —
                // the window grew and shrank as he moved between keyboards. He saw it
                // immediately: "it gets larger and smaller if i type on the computer or
                // on the iphone, they appear to be competing."
                //
                // `manual` stops the negotiation outright and pins the window to the
                // size given. Both clients then draw the same geometry and nothing
                // shifts it. His ruling, having been told the cost: "im okay if my
                // terminal is forced to use 33x29."
                //
                // ⚠️ THE COST IS REAL AND IT IS HIS MAC. A window taller than his Mac
                // Terminal means the Mac shows only part of the session. That is why
                // this is a toggle and off by default rather than something the app
                // decides.
                let prefix: String
                if claim, want.0 > 0, want.1 > 0 {
                    prefix = "tmux set-option -t \(target) window-size manual 2>/dev/null; "
                           + "tmux resize-window -t \(target) -x \(want.0) -y \(want.1) 2>/dev/null; "
                } else {
                    prefix = ""
                }
                // ⛔ TERM=vt100 — HIS INSTRUCTION, 2026-09-14: "i want tmux to treat our
                // connection vt100" · "our terminal client is dumber than dumb it cant
                // display ansi of any kind."
                //
                // ⭐ THIS IS THE ONE LEVER THAT WORKS FROM THIS SIDE, and it was MEASURED
                // before it was written, against a real tmux client driven over a PTY:
                //
                //     TERM=xterm-256color   1506 bytes   12 colour sequences
                //     TERM=vt100            1084 bytes    0 colour sequences
                //
                // tmux keeps its own screen and re-renders it for EVERY attached client
                // using that client's terminfo. Declare a terminal with no colour and it
                // simply does not send any — even while the program inside the session is
                // still emitting it, and even while his Mac client sees full colour.
                // ⭐ 28% fewer bytes on the wire, which is the phone's gain too.
                //
                // ⚠️ IT IS NOT A SERVER CHANGE. TERM is an environment variable on the
                // client process this command starts. Nothing is set, no option is
                // written, and the session is left exactly as it was found — the same
                // reasoning that allows typing `tmux attach` at all.
                //
                // ⛔ WHAT IT DOES NOT FIX, measured in the same run: the UTF-8 box
                // characters tmux draws pane borders with — 480 non-ASCII bytes, present
                // in EVERY configuration tried, including LANG=C. The server decided
                // UTF-8 when it started and an attaching client cannot talk it out of it.
                // Those have to be mapped to ASCII in the emulator instead.
                try await outbound.write(ByteBuffer(string:
                    "\(prefix)TERM=vt100 tmux attach -t \(target)\r"))

                for try await chunk in inbound {
                    let text: String
                    switch chunk {
                    case .stdout(let buffer): text = String(buffer: buffer)
                    case .stderr(let buffer): text = String(buffer: buffer)
                    }
                    await MainActor.run {
                        self.charsReceived += text.count
                        self.rawTail += text
                        if self.rawTail.count > Self.rawTailLimit {
                            self.rawTail = String(self.rawTail.suffix(Self.rawTailLimit))
                        }
                        self.emulator.feed(text)
                        self.ascii.feed(text)
                    }
                }
            }
            await MainActor.run {
                if self.state.isLive { self.state = .idle }
            }
        } catch {
            await MainActor.run { self.state = .failed(Self.describe(error)) }
        }
    }

    // MARK: - Typing

    /// Send what the user typed, followed by Return.
    ///
    /// ⛔ RETURN IS CARRIAGE RETURN, `\r` — NOT `\n`. This shipped as `\n` in build 84
    /// and nothing sent: "it doesnt send when i send." A line-mode shell accepts a
    /// newline, which is why the `tmux attach` line worked and hid the bug, but a
    /// full-screen program in RAW mode — Claude Code's own prompt, vim, less — reads
    /// the keyboard byte for byte and the Return key is 0x0D. A 0x0A arrives as a
    /// different key entirely and the prompt just sits there.
    ///
    /// Nothing is echoed locally. The far side echoes typed characters itself, and
    /// echoing here as well is how you get every letter twice — the same doubling that
    /// bit the voice channel on 2026-09-12 when two readers watched one file.
    func send(_ line: String) {
        guard let writer, state.isLive else { return }
        let body = stampMessages ? "[\(Self.clock()) LH \(BuildStamp.number)] \(line)" : line
        Task {
            // ⛔ THE RETURN IS A SEPARATE WRITE, AND THE PAUSE IS LOAD-BEARING.
            //
            // "And when I press send i had to press enter on my mac" — the text landed
            // in the prompt and just sat there. Sending `body + "\r"` in ONE write is a
            // single burst arriving in one read on the far side, and a full-screen TUI
            // reads that as PASTED TEXT: the carriage return becomes a character in the
            // pasted block rather than the Return key. That is the whole reason a paste
            // of several lines does not submit itself.
            //
            // Shell Citadel arrived at the same answer by a different road — it pastes
            // through a tmux buffer and then issues `send-keys Enter` as its own step.
            // Two deliveries, not one. Over a raw PTY the equivalent is two writes with
            // enough of a gap that they cannot coalesce.
            try? await writer.write(ByteBuffer(string: body))
            try? await Task.sleep(for: .milliseconds(60))
            try? await writer.write(ByteBuffer(string: "\r"))
        }
    }

    /// HH:mm — the same shape Shell Citadel stamps, so the two apps' markers line up in
    /// the capture log rather than needing two formats parsed.
    private static func clock(at date: Date = Date()) -> String {
        let f = DateFormatter()
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    /// ⛔ TWO KEYSTROKES IN ONE PRESS: accept the suggestion, then run it.
    ///
    /// His report, 2026-09-14: "the check mark doesnt press right arrow and return it
    /// just makes the keyboard dissappear."
    ///
    /// Return was deliberately unbound here so that only Send sends — his ruling of
    /// 2026-09-13, "the return sennds the send should only send" — which left the key
    /// doing nothing at all. Shell Citadel solved this at build 115 and Lighthouse never
    /// got the port; this is that port.
    ///
    /// ⚠️ IT DOES NOT SEND THE DRAFT, and that distinction is the whole point of the
    /// earlier ruling. It sends one arrow and one Return to the far side and leaves his
    /// text alone.
    ///
    /// ⚠️ THE PAUSE IS LOAD-BEARING. The arrow loads Claude Code's suggested command into
    /// the prompt and the far side needs a moment to redraw it; the two writes sent back
    /// to back can arrive before the suggestion is in place, and then Return runs an empty
    /// line.
    func acceptSuggestion() {
        guard let writer, state.isLive else { return }
        Task {
            try? await writer.write(ByteBuffer(string: "\u{1B}[C"))
            try? await Task.sleep(for: .milliseconds(60))
            try? await writer.write(ByteBuffer(string: "\r"))
        }
    }

    /// Send raw bytes with no newline — for keys that are not text (Escape, Ctrl-C).
    func sendRaw(_ bytes: String) {
        guard let writer, state.isLive else { return }
        Task {
            try? await writer.write(ByteBuffer(string: bytes))
        }
    }

    // MARK: - Size

    /// Tell the far side how big this screen really is.
    ///
    /// The PTY is requested at 80x24 because a size has to be given before the view
    /// has been laid out. This corrects it once the phone knows its own geometry —
    /// without it tmux keeps drawing 80 columns and the right-hand third falls off the
    /// screen, which reads as a broken emulator rather than a wrong size.
    ///
    /// ⚠️ tmux sizes a window to the SMALLEST attached client, so this shrinks his Mac
    /// window too. That is a real consequence and it is his to rule on — "screen sixe
    /// does not matter yet" was about not changing options on his session, and this
    /// changes nothing but our own window size, which is what the protocol is for.
    /// ⛔ THE FAR SIDE IS ALWAYS TOLD 85x20, WHATEVER THE PHONE IS DOING.
    ///
    /// His instruction, 2026-09-14: "i dont want our iphone to tell tmux the screen
    /// state, i want it to report 85x20 when connected no matter what the user has
    /// selected in iphone preferences. if the user changes colums and lines i dont want
    /// it reported to tmux, i want it to stay local to the iphone only."
    ///
    /// ⚠️ THE ARGUMENTS ARE IGNORED ON PURPOSE. The signature is kept so every existing
    /// caller still compiles and still means "make sure the far side knows our size" —
    /// it is simply no longer the phone's size. Deleting the callers instead would have
    /// scattered this decision across four files.
    ///
    /// What this buys: his Mac window stops being resized by his phone, the session
    /// stops changing shape when he rotates or changes text size, and the phone lays out
    /// the text at its own width from its own buffer.
    static let farSideCols = 85
    static let farSideRows = 20

    func resizePTY(rows _: Int = 0, cols _: Int = 0) {
        let rows = Self.farSideRows
        let cols = Self.farSideCols
        wantRows = rows
        wantCols = cols
        guard let writer, state.isLive else { return }
        let pin = claimWindowSize
        let session = tmuxSession
        Task {
            try? await writer.changeSize(cols: cols, rows: rows, pixelWidth: 0, pixelHeight: 0)
            // A manual window does NOT follow a client resize — that is the point of it —
            // so changing text size or rotating has to re-pin explicitly or the screen
            // stays the shape it was when he connected.
            if pin, !session.isEmpty {
                let t = Self.shellQuoted(session)
                try? await writer.write(ByteBuffer(string:
                    "tmux resize-window -t \(t) -x \(cols) -y \(rows) 2>/dev/null\r"))
            }
        }
    }

    // MARK: - Closing

    /// Detach and hang up.
    ///
    /// ⛔ DETACH, NEVER `exit`. `Ctrl-b d` leaves the session running on the Mac;
    /// typing `exit` would END Claude's session and take the conversation with it.
    /// Closing a phone screen must never be able to kill work on his desk.
    func disconnect() {
        sendRaw("\u{02}d")          // Ctrl-b, then d
        pump?.cancel()
        pump = nil
        writer = nil
        let client = self.client
        self.client = nil
        state = .idle
        Task { try? await client?.close() }
    }

    // MARK: - Plumbing

    /// Single-quote for the remote shell. A session name with a space — "MB Claude",
    /// which is what the Mac's session is called as of 2026-09-13 — is two arguments
    /// without this, and `tmux attach -t MB` finds nothing.
    private static func shellQuoted(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// Say what actually failed. A raw Citadel error names a channel, not a cause.
    private static func describe(_ error: Error) -> String {
        let raw = String(describing: error)
        if raw.contains("authentication") || raw.contains("Authentication") {
            return "Authentication failed — check the username and saved password."
        }
        if raw.contains("connect") || raw.contains("refused") || raw.contains("timed out") {
            return "Could not reach the Mac — check the host, the port, and that Remote Login is on."
        }
        return raw
    }
}
