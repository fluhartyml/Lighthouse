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
//  ⚠️ RAW BYTES ARE KEPT RAW. This holds the stream as text and does nothing clever
//  with it — no ANSI interpretation, no cursor emulation, no reflow. Escape sequences
//  will show as visible junk until a real emulator goes in behind it. That is the
//  honest first state: the connection is real even though the rendering is not, and
//  faking the rendering would hide whether the connection works.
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

    /// Everything the far side has sent, as text.
    ///
    /// Capped, because a tmux attach replays the visible screen and then streams
    /// forever — an all-day session would grow this without bound and take the view
    /// down with it. Trimming from the FRONT keeps the newest text, which is the part
    /// anyone is looking at.
    private(set) var screen: String = ""

    private static let screenLimit = 200_000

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
        screen = ""

        let destination = profile.destination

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
                // Nothing but the attach. No options set, no config touched.
                try await outbound.write(ByteBuffer(string:
                    "tmux attach -t \(Self.shellQuoted(session))\r"))

                for try await chunk in inbound {
                    let text: String
                    switch chunk {
                    case .stdout(let buffer): text = String(buffer: buffer)
                    case .stderr(let buffer): text = String(buffer: buffer)
                    }
                    await MainActor.run { self.append(text) }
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
        Task {
            try? await writer.write(ByteBuffer(string: line + "\r"))
        }
    }

    /// Send raw bytes with no newline — for keys that are not text (Escape, Ctrl-C).
    func sendRaw(_ bytes: String) {
        guard let writer, state.isLive else { return }
        Task {
            try? await writer.write(ByteBuffer(string: bytes))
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

    private func append(_ text: String) {
        screen += text
        if screen.count > Self.screenLimit {
            screen = String(screen.suffix(Self.screenLimit))
        }
    }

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
