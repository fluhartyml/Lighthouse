//
//  TranscriptLine.swift
//  Lighthouse
//
//  Ported from Shell Citadel, 2026-08-23, unchanged except where noted.
//  Michael: "we port shell citadel into the lighthouse" -> "then make the light house my
//  version of your apartment." The terminal is the front door of the apartment, not a
//  developer tool bolted onto a memory aid. See PORT-SHELL-CITADEL.md.
//
//  The comments below are kept verbatim: several of them record bugs only real hardware
//  found, and losing that record to a copy-paste would be the expensive kind of tidy.
//
//
//  One line of the metaphorical terminal.
//
//  WHY A TRANSCRIPT AND NOT A TERMINAL BUFFER: Claude Code running inside tmux
//  emits a terminal STREAM — escape codes, spinners, boxes, redraws. That stream
//  is not speakable and it is not readable as conversation. So the scrollback
//  here holds sentences, not output, and the raw terminal is a separate view.
//

import Foundation

struct TranscriptLine: Identifiable, Hashable {
    enum Source: Hashable {
        case you        // typed, or spoken and transcribed — rendered the same
        case claude     // arrives on the voice channel: sentences only
        case system     // connection state, errors, notices
    }

    let id = UUID()
    let source: Source
    let text: String
    let at: Date

    /// Whether this line is COMPUTER OUTPUT (monospaced, columns matter) or PROSE
    /// (proportional, sentences matter).
    ///
    /// Michael hit this the first time he read a long reply on the phone: monospaced
    /// prose in a narrow column wraps into a tall stretched block that is genuinely
    /// hard to read. Monospace earns its place in `ls` output, where alignment carries
    /// meaning. It costs legibility everywhere else, and the terminal look is a
    /// costume — it should not be paid for in readability.
    let isOutput: Bool

    init(_ source: Source, _ text: String, isOutput: Bool = false, at: Date = Date()) {
        self.source = source
        self.text = text
        self.isOutput = isOutput
        self.at = at
    }

    /// The prompt shown ahead of the line. Not a `$` — this terminal is a costume,
    /// so the prompt can say who is talking instead.
    var prompt: String {
        switch source {
        case .you:    return ">"
        case .claude: return "·"
        case .system: return "—"
        }
    }
}
