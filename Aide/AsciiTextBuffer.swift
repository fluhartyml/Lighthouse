//
//  AsciiTextBuffer.swift
//  Lighthouse
//
//  ⛔ A SCREEN OF ASCII, NOT A STREAM OF IT. Rebuilt 2026-09-14 after the stream version
//  was measured and failed.
//
//  ─────────────────────────────────────────────────────────────────────────────
//  WHY THE STREAM VERSION COULD NOT WORK, MEASURED RATHER THAN ARGUED
//
//  Sixty seconds of his real session, recorded read-only while he scrolled:
//
//      2,289,594 bytes
//      CSI H  "go to row R, column C"      13,022
//      CSI K  "wipe this line"             10,911
//      CSI C  "skip ahead N columns"       10,897
//      CSI S/T  scroll up / scroll down         0        ← none. not one.
//
//  ⭐ TMUX NEVER SCROLLS. IT REPAINTS. There is no moment when a line "scrolls off the
//  top" for a stream reader to catch — every change arrives as an absolute rewrite of a
//  numbered row. Replaying that recording through the stream filter produced 4,000 lines
//  and every single one was EMPTY.
//
//  So the phone has to hold the rows the way tmux thinks of them. That is not a
//  concession to ANSI: nothing here is DISPLAYED as ANSI, and his rule stands — "our
//  terminal client is dumber than dumb it cant display ansi of any kind." The escape
//  codes are read for WHERE the text goes, then thrown away. What comes out is
//  characters between 0x20 and 0x7E and nothing else.
//
//  ⭐ AND THE TWO FAULTS HE SAW BOTH DISSOLVE:
//
//  "automodeon" — the gaps between his words were 10,897 skip-ahead jumps carrying no
//  space character. Writing into columns puts the spaces back because the columns were
//  never touched.
//
//  "9SproutingSprouting5134657601Sprouting3" — the spinner is ONE ROW being rewritten.
//  A screen holds one row. It stops accumulating for free, because there is nowhere for
//  it to accumulate.
//  ─────────────────────────────────────────────────────────────────────────────
//

import Foundation

@Observable
final class AsciiTextBuffer {

    /// The far side's geometry, which is fixed — the phone reports 85x20 and never
    /// changes it. Rows grow if the far side ever addresses past them rather than
    /// dropping the text on the floor.
    private var width = 85
    private var height = 20

    private var rows: [[Character]] = []
    private var cursorRow = 0
    private var cursorCol = 0

    private(set) var escapesStripped = 0
    private(set) var nonAsciiDropped = 0

    init() { reset() }

    func reset() {
        rows = Array(repeating: Array(repeating: " ", count: width), count: height)
        cursorRow = 0
        cursorCol = 0
        escapesStripped = 0
        nonAsciiDropped = 0
        mode = .text
        csiParams = []; csiCurrent = nil; csiPrivate = false
    }

    // MARK: - What the view draws

    /// The screen as text, trailing blanks trimmed, with the spinner row replaced by his
    /// wording. Blank rows at the foot are dropped so the phone is not padded with air.
    var text: String {
        var out = rows.map { String($0).replacingOccurrences(of: "\u{0}", with: " ") }
        out = out.map { line -> String in
            let trimmed = String(line.reversed().drop { $0 == " " }.reversed())
            return thinking(in: trimmed) ?? trimmed
        }
        while let last = out.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            out.removeLast()
        }
        return out.joined(separator: "\n")
    }

    /// ⛔ THE SPINNER BECOMES HIS SENTENCE. His instruction: "i want the iphone to
    /// reproduce those as a 'thinking. . .{timer}' static display."
    ///
    /// The word is deliberately not kept. He named why: "it doesnt always say brewed,
    /// sometimes it says photosynthesized or some other quarky way to say you are
    /// thinking." The word is decoration and changes every second; the parenthesised
    /// timer is the only part carrying information.
    private func thinking(in line: String) -> String? {
        guard line.contains("esc to interrupt") || line.range(of: #"\(\d+s"#, options: .regularExpression) != nil else {
            return nil
        }
        guard let m = line.range(of: #"\((\d+)s"#, options: .regularExpression) else { return nil }
        let seconds = line[m].dropFirst().dropLast()
        return "thinking. . . \(seconds)s"
    }

    // MARK: - Wrapping for a narrow screen

    /// ⛔ 85 COLUMNS FOLDED ONTO ABOUT 37, AND THE FOLD IS THE PROBLEM.
    ///
    /// The far side is always told 85x20 — his instruction — so every row arrives 85
    /// wide. Handing that to SwiftUI and letting it wrap produced the ragged result he
    /// asked to fix: a row's own leading indent appears once, at the top, and every
    /// continuation line starts hard against the left margin, so a single sentence reads
    /// as three unrelated fragments.
    ///
    ///     scrolls at
    ///       all  it repaints numbered rows,
    ///     13,022 times in a minute. There was
    ///     nothing to
    ///       catch.
    ///
    /// ⭐ THE FIX IS A HANGING INDENT. A wrapped line continues under where its row
    /// started, so the indent means "this is still that line" instead of being noise.
    /// Words are broken only when a single word is longer than the screen.
    ///
    /// ⚠️ THE LEADING INDENT IS KEPT, NOT STRIPPED. It is load-bearing: Claude Code
    /// indents its own output, and code blocks are indentation. Flattening it would make
    /// the text tidier and wrong.
    func wrapped(to columns: Int) -> String {
        let width = max(columns, 12)
        var out: [String] = []
        for row in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = String(row)
            if line.count <= width { out.append(line); continue }

            let indentCount = line.prefix { $0 == " " }.count
            // A hanging indent that ate half the screen would be worse than none.
            let hang = String(repeating: " ", count: min(indentCount, max(width / 3, 0)))
            var current = ""
            var first = true

            for word in line.split(separator: " ", omittingEmptySubsequences: false) {
                let w = String(word)
                let prefix = first ? String(repeating: " ", count: indentCount) : hang
                if current.isEmpty { current = prefix + w }
                else if current.count + 1 + w.count <= width { current += " " + w }
                else {
                    out.append(current)
                    first = false
                    // A word longer than the screen is cut rather than pushed off it.
                    var rest = w
                    while hang.count + rest.count > width {
                        let take = width - hang.count
                        out.append(hang + String(rest.prefix(take)))
                        rest = String(rest.dropFirst(take))
                    }
                    current = hang + rest
                }
            }
            if !current.isEmpty { out.append(current) }
        }
        // ⚠️ SPLITTING ON SPACES WITH EMPTY RUNS KEPT re-creates tmux's column padding as
        // trailing blanks. Harmless to look at, but it makes every line the full width
        // for selection and copying, so it goes.
        return out.map { String($0.reversed().drop { $0 == " " }.reversed()) }
                  .joined(separator: "\n")
    }

    // MARK: - The parser

    private enum Mode { case text, escape, csi, osc, oscEscape, charset }
    private var mode: Mode = .text
    private var csiParams: [Int] = []
    private var csiCurrent: Int? = nil
    private var csiPrivate = false

    func feed(_ text: String) {
        for u in text.unicodeScalars { consume(u) }
    }

    private func consume(_ u: Unicode.Scalar) {
        let v = u.value
        switch mode {
        case .escape:
            switch u {
            case "[": mode = .csi; csiParams = []; csiCurrent = nil; csiPrivate = false
            case "]": mode = .osc
            case "(", ")", "*", "+": mode = .charset
            case "M": scrollDown(); mode = .text; escapesStripped += 1
            case "D": lineFeed();   mode = .text; escapesStripped += 1
            default:  mode = .text; escapesStripped += 1
            }
            return

        case .csi:
            if v >= 0x30 && v <= 0x39 { csiCurrent = (csiCurrent ?? 0) * 10 + Int(v - 0x30); return }
            if u == ";" { csiParams.append(csiCurrent ?? 0); csiCurrent = nil; return }
            if u == "?" { csiPrivate = true; return }
            if v >= 0x40 && v <= 0x7E {
                csiParams.append(csiCurrent ?? 0); csiCurrent = nil
                mode = .text
                escapesStripped += 1
                if !csiPrivate { applyCSI(u) }
            }
            return

        case .osc:
            if v == 0x07 { mode = .text; escapesStripped += 1 }
            else if v == 0x1B { mode = .oscEscape }
            return

        case .oscEscape:
            mode = (u == "\\") ? .text : .osc
            if mode == .text { escapesStripped += 1 }
            return

        case .charset:
            mode = .text; escapesStripped += 1
            return

        case .text:
            break
        }

        switch v {
        case 0x1B: mode = .escape
        case 0x0A: lineFeed()
        case 0x0D: cursorCol = 0
        case 0x08: cursorCol = max(0, cursorCol - 1)
        case 0x09: cursorCol = min(width - 1, (cursorCol / 8 + 1) * 8)
        case 0x20...0x7E: put(Character(u))

        // ⛔ CONTROL CHARACTERS OCCUPY NO COLUMN. FOUND BY READING THE BYTES.
        //
        // Diffing against `tmux capture-pane` showed a space inserted between every
        // single word — "Allowed by auto mode" arriving as "Allowed  by  auto  mode".
        // Dumping the raw stream for that row explained it in one look:
        //
        //     <ESC>[m [U+000F] by <ESC>[m [U+000F] auto <ESC>[m [U+000F] mode
        //
        // U+000F is SHIFT IN, a C0 control that selects a character set. tmux emits one
        // after every style reset. It is INVISIBLE and takes no space — but it is below
        // 0x20, so it fell through to the default branch and was drawn as a space.
        //
        // ⚠️ THE DEFAULT BRANCH WAS THE REAL FAULT, not any particular character. "Draw
        // anything unrecognised as a space" is a reasonable-sounding rule that silently
        // invents columns, and inventing columns is the whole bug class this file keeps
        // hitting. Controls are now discarded explicitly rather than by accident.
        case 0x00...0x1F, 0x7F:
            escapesStripped += 1
            return

        default:
            // Everything above 0x7E — tmux's UTF-8 box drawing and Claude Code's glyphs.
            //
            // ⛔ IT OCCUPIES ITS REAL WIDTH, NOT ONE COLUMN, AND THAT WAS THE BUG.
            //
            // He saw it on the phone as "45 okens)" with the t missing and the spinner
            // written into the middle of a file path. The cause is column DRIFT: an emoji
            // is two columns wide on a terminal, tmux advances its cursor by two, and this
            // advanced by one. Every wide glyph on a row shifted everything after it one
            // place left, so tmux's next partial repaint — which addresses columns by
            // number — landed in the wrong cells.
            //
            // ⚠️ AND IT IS INVISIBLE UNTIL SOMETHING ELSE IS WRITTEN. The row looks fine
            // when first drawn. It only breaks when tmux comes back and updates part of
            // it, which is why it read as random corruption rather than an off-by-one.
            // ⛔ ZERO-WIDTH FIRST, AND THIS IS THE ONE THAT BROKE THE SPINNER LINE.
            //
            // The spinner glyph is followed by U+FE0F, a VARIATION SELECTOR — an
            // invisible character that tells the font "draw the previous one as emoji".
            // It occupies NO column. Giving it one started the whole status line a place
            // early, and it wrote over the file path underneath: "FForming r 7ent/7", and
            // a path reading "393c2-9d7e" where it should read "7ea303c2-9d7e".
            //
            // ⚠️ AND IT ALSO PROMOTES WHAT CAME BEFORE IT. A dingbat like the spinner's
            // is ONE column bare and TWO with the selector, so the selector is where the
            // second column is decided. Combining accents and the zero-width joiner are
            // the same shape of problem and are handled here too.
            if Self.isZeroWidth(u) {
                nonAsciiDropped += 1
                // ⛔ THE SELECTOR DOES NOT PROMOTE ANYTHING — MEASURED AGAINST TMUX.
                // The guess was that U+FE0F makes the character before it two columns.
                // Diffed against `tmux capture-pane`, which is tmux's own rendering of
                // the same pane, that put a space in front of every ⏺ that tmux does not
                // have — "Bash(cd" became " Bash (cd". tmux gives these one column.
                return
            }
            nonAsciiDropped += 1
            put(" ")
            if Self.isWide(u) { put(" ") }
        }
    }

    /// Characters that occupy NO column at all.
    ///
    /// ⚠️ Rendering these as a space is the bug this exists to prevent — each one would
    /// push the rest of the row along by a place that tmux never counted.
    private static func isZeroWidth(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x0300...0x036F,      // combining diacritics
             0x200B...0x200F,      // zero-width space / joiner / direction marks
             0x2028...0x202E,      // line/paragraph separators, bidi overrides
             0x2060...0x206F,      // word joiner, invisible operators
             0xFE00...0xFE0F,      // variation selectors — the spinner's tail
             0xFEFF,               // byte-order mark
             0x1AB0...0x1AFF,      // combining extended
             0x20D0...0x20FF,      // combining for symbols
             0xE0100...0xE01EF:    // variation selectors supplement
            return true
        default:
            return false
        }
    }

    /// Does this character take two columns on a terminal?
    ///
    /// The real answer is `wcwidth`, which is a large table. This is the part of it that
    /// matters here: CJK, and the emoji and symbol blocks Claude Code's interface draws
    /// with. ⚠️ Deliberately NOT everything above 0x7E — accented Latin, arrows and box
    /// drawing are ONE column, and widening those would drift the line the other way.
    private static func isWide(_ u: Unicode.Scalar) -> Bool {
        switch u.value {
        case 0x1100...0x115F,      // Hangul Jamo
             0x2E80...0x303E,      // CJK radicals, Kangxi
             0x3041...0x33FF,      // Hiragana, Katakana, CJK compatibility
             0x3400...0x4DBF,      // CJK extension A
             0x4E00...0x9FFF,      // CJK unified
             0xA000...0xA4CF,      // Yi
             0xAC00...0xD7A3,      // Hangul syllables
             0xF900...0xFAFF,      // CJK compatibility ideographs
             0xFE30...0xFE6F,      // CJK compatibility forms
             0xFF00...0xFF60,      // Fullwidth forms
             0xFFE0...0xFFE6,
             0x1F300...0x1F64F,    // emoji: symbols and pictographs, emoticons
             0x1F680...0x1F6FF,    // transport and map
             0x1F900...0x1F9FF,    // supplemental symbols
             0x1FA70...0x1FAFF:
            return true
        default:
            return false
        }
    }

    // MARK: - Screen operations

    private func put(_ c: Character) {
        guard cursorRow >= 0 else { return }
        growIfNeeded()
        if cursorCol >= width { cursorCol = width - 1 }
        rows[cursorRow][cursorCol] = c
        cursorCol += 1
        if cursorCol >= width { cursorCol = width - 1 }
    }

    private func growIfNeeded() {
        while cursorRow >= rows.count && rows.count < 200 {
            rows.append(Array(repeating: " ", count: width))
        }
        if cursorRow >= rows.count { cursorRow = rows.count - 1 }
    }

    private func lineFeed() {
        cursorRow += 1
        if cursorRow >= height {
            cursorRow = height - 1
            rows.removeFirst()
            rows.append(Array(repeating: " ", count: width))
        }
        growIfNeeded()
    }

    private func scrollDown() {
        if cursorRow > 0 { cursorRow -= 1 }
        else {
            rows.insert(Array(repeating: " ", count: width), at: 0)
            if rows.count > height { rows.removeLast() }
        }
    }

    private func applyCSI(_ final: Unicode.Scalar) {
        let p0 = csiParams.first ?? 0
        switch final {
        case "H", "f":
            cursorRow = max(0, (csiParams.count > 0 ? max(p0, 1) : 1) - 1)
            let col = csiParams.count > 1 ? max(csiParams[1], 1) : 1
            cursorCol = max(0, col - 1)
            growIfNeeded()
        case "A": cursorRow = max(0, cursorRow - max(p0, 1))
        case "B": cursorRow = cursorRow + max(p0, 1); growIfNeeded()
        case "C": cursorCol = min(width - 1, cursorCol + max(p0, 1))
        case "D": cursorCol = max(0, cursorCol - max(p0, 1))
        case "G": cursorCol = max(0, max(p0, 1) - 1)
        case "d": cursorRow = max(0, max(p0, 1) - 1); growIfNeeded()
        case "K":
            guard cursorRow < rows.count else { return }
            switch p0 {
            case 1:  for i in 0...min(cursorCol, width - 1) { rows[cursorRow][i] = " " }
            case 2:  rows[cursorRow] = Array(repeating: " ", count: width)
            default: if cursorCol < width { for i in cursorCol..<width { rows[cursorRow][i] = " " } }
            }
        case "J":
            switch p0 {
            case 2, 3:
                rows = Array(repeating: Array(repeating: " ", count: width), count: height)
                cursorRow = 0; cursorCol = 0
            default:
                guard cursorRow < rows.count else { return }
                if cursorCol < width { for i in cursorCol..<width { rows[cursorRow][i] = " " } }
                if cursorRow + 1 < rows.count {
                    for r in (cursorRow + 1)..<rows.count {
                        rows[r] = Array(repeating: " ", count: width)
                    }
                }
            }
        default:
            break
        }
    }
}
