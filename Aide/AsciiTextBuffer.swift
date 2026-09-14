//
//  AsciiTextBuffer.swift
//  Lighthouse
//
//  ⛔ THE PHONE KEEPS THE TEXT. THE SERVER KEEPS NOTHING FOR US.
//
//  His specification, 2026-09-14, read back and confirmed:
//
//    "our terminal client is dumber than dumb it cant display ansi of any kind"
//    "does it send text characters and non ascii sequences like escape codes that can
//     be filtered out on the iphone?" — yes
//    "can that filtered text now be considered pure ascii?" — yes
//    "are you ... able to buffer the text only on the iphone?" — yes
//
//  ─────────────────────────────────────────────────────────────────────────────
//  WHAT THIS IS, AND WHAT IT REPLACES
//
//  `TerminalEmulator` mirrors tmux's screen cell for cell. That is why the right-hand
//  columns fall off a phone: tmux draws 85 wide and the phone can show about 37, so
//  everything past column 37 is simply not on screen.
//
//  This keeps TEXT instead of a grid. Once the escape codes are stripped, what is left
//  is characters, and characters can be laid out at whatever width the phone happens to
//  be. He made that point himself when I claimed the cutoff was permanent:
//  "no it doesnt if you answered me honestly about stripping everything from the tmux to
//  the iphones local buffer." He was right.
//
//  ⛔ NOTHING HERE REACHES THE FAR SIDE. No wheel events, no copy-mode, no options. It
//  reads bytes that were being received anyway. It works against a Raspberry Pi.
//  ─────────────────────────────────────────────────────────────────────────────
//

import Foundation

@Observable
final class AsciiTextBuffer {

    /// Every line kept, oldest first. Plain characters only — no escapes, no colour,
    /// nothing above 0x7E.
    private(set) var lines: [String] = []

    /// The line still being written, not yet terminated by a newline.
    private(set) var current: String = ""

    /// Counted so the instrument strip can show the filter working rather than asserting
    /// that it does.
    private(set) var escapesStripped = 0
    private(set) var nonAsciiDropped = 0

    /// Roughly a hundred screens on a phone. Old lines fall off the front; this is a
    /// phone, not an archive.
    private let limit = 4_000

    // MARK: - The parser state
    //
    // ⚠️ A STATE MACHINE, NOT A REGULAR EXPRESSION. Escape sequences arrive split across
    // reads — the ESC in one packet and the final byte in the next — so anything that
    // matches against a whole string will miss them at packet boundaries and print the
    // tail as text. That exact failure has already cost this project three builds, on
    // CRLF, and the lesson was the same: parse the stream, not a snapshot.
    private enum Mode {
        case text
        case escape          // saw ESC
        case csi             // saw ESC [
        case osc             // saw ESC ]  — runs to BEL or ESC \
        case oscEscape       // inside OSC, saw ESC (expecting \)
        case charset         // saw ESC ( or ESC ) — one more byte to swallow
    }
    private var mode: Mode = .text

    func reset() {
        lines.removeAll()
        current = ""
        escapesStripped = 0
        nonAsciiDropped = 0
        mode = .text
    }

    // MARK: - Feeding

    /// Push received text through the filter.
    func feed(_ text: String) {
        for scalar in text.unicodeScalars {
            consume(scalar)
        }
        trim()
    }

    private func consume(_ u: Unicode.Scalar) {
        let v = u.value

        switch mode {
        case .escape:
            switch u {
            case "[":  mode = .csi
            case "]":  mode = .osc
            case "(", ")", "*", "+": mode = .charset
            default:   mode = .text; escapesStripped += 1   // two-byte escape, done
            }
            return

        case .csi:
            // A CSI ends at the first byte in 0x40...0x7E.
            if v >= 0x40 && v <= 0x7E {
                mode = .text
                escapesStripped += 1
                // ⛔ ONE ESCAPE IS NOT DISCARDED, AND IT IS THE ONE THAT MATTERS.
                // `CSI K` erases the line from the cursor. Claude Code redraws its
                // status line with it on every tick. Throwing it away is what turned one
                // spinner into a hundred buffered copies of itself — the thing he spotted
                // before it was ever built: "the *actioning or *photosynthesizing
                // animations with the countup timers".
                if u == "K" { current = "" }
                // `CSI J` clears the screen. Treat it as a fresh start on the live line
                // rather than as content.
                if u == "J" { current = "" }
            }
            return

        case .osc:
            if v == 0x07 { mode = .text; escapesStripped += 1 }      // BEL
            else if v == 0x1B { mode = .oscEscape }
            return

        case .oscEscape:
            // ESC \ is the string terminator. Anything else means the OSC continues.
            mode = (u == "\\") ? .text : .osc
            if mode == .text { escapesStripped += 1 }
            return

        case .charset:
            mode = .text
            escapesStripped += 1
            return

        case .text:
            break
        }

        switch v {
        case 0x1B:                       // ESC
            mode = .escape
            return
        case 0x0A:                       // LF — ends the line
            lines.append(current)
            current = ""
            return
        case 0x0D:
            // ⛔ CR IS "GO BACK TO COLUMN ONE", NOT "NOTHING". An animated status line is
            // written, then a CR brings the cursor home and it is written again over the
            // top. THAT is what makes it one line instead of many, and the information
            // lives in this single byte. Dropping it — which the first version of this
            // file did — is what would have filled the buffer with the spinner.
            current = ""
            return
        case 0x09:                       // TAB — kept, it is ASCII and it is layout
            current.append("\t")
            return
        case 0x20...0x7E:                // printable ASCII
            current.unicodeScalars.append(u)
            return
        default:
            // ⛔ EVERYTHING ELSE GOES, and this is the line that makes the claim true.
            // Control characters below 0x20, DEL, and every byte above 0x7E — which is
            // where tmux's UTF-8 box drawing lives. Measured at 480 bytes for a single
            // pane border, and neither TERM nor LANG could stop the server sending them.
            nonAsciiDropped += 1
            return
        }
    }

    private func trim() {
        if lines.count > limit {
            lines.removeFirst(lines.count - limit)
        }
    }

    // MARK: - The live line

    /// ⛔ THE LINE STILL BEING REWRITTEN IS NOT PART OF THE TRANSCRIPT. It is held apart
    /// so the view can draw it once, in place, as a status readout — which is exactly
    /// what he asked for: "i want the iphone to reproduce those as a
    /// 'thinking. . .{timer}' static display".
    var liveLine: String { current.trimmingCharacters(in: .whitespaces) }

    /// A spinner line reduced to his wording. Nil when the live line is ordinary text —
    /// a half-typed command must never be mistaken for a status and hidden.
    ///
    /// The tell is a parenthesised elapsed time, `(12s`, which every one of these
    /// carries no matter which word it is wearing that second — Actioning,
    /// Photosynthesizing, Cooking. The word is decoration; the timer is the signal.
    var thinkingStatus: String? {
        let line = liveLine
        guard let m = line.range(of: #"\((\d+)s"#, options: .regularExpression) else { return nil }
        let seconds = line[m].dropFirst().dropLast()
        return "thinking. . . \(seconds)s"
    }

    /// Everything as one string, including the unfinished line.
    var text: String {
        lines.joined(separator: "\n")
    }
}
