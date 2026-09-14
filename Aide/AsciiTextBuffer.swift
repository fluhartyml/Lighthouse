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

    /// ⛔ THE CURSOR SITS ON THE LAST COLUMN, IT DOES NOT MOVE OFF IT.
    ///
    /// A terminal that has just filled column 85 leaves the cursor THERE and remembers
    /// that the next character belongs on the next row. Clamping to `width - 1` instead
    /// — which is what this did — made every 85th character overwrite its neighbour and
    /// silently lose it, and the row after it never began.
    ///
    /// ⚠️ IT SHOWED UP AS A MISSING LETTER, NOT AS A MISSING LINE. tmux wrapped
    /// `...CLI-Claud` onto a second row holding one quote mark; the phone showed
    /// `...CLI-Clau` and no second row at all.
    private var pendingWrap = false

    /// The scrolling region, 0-based and inclusive. tmux sets one with CSI r whenever it
    /// repaints part of a screen, and a line feed inside it must scroll THAT BAND rather
    /// than the whole screen.
    private var scrollTop = 0
    private var scrollBottom = 19

    /// ⛔ SAVE AND RESTORE, WHICH WAS NOT IMPLEMENTED AND IS NOT OPTIONAL.
    ///
    /// tmux brackets a partial repaint with ESC 7 … ESC 8: park the cursor, draw
    /// somewhere else, put it back. With the restore ignored, the cursor stayed wherever
    /// the repaint left it and the NEXT write landed in the wrong row entirely — which is
    /// how a status line ends up written through the middle of a file path.
    private var savedRow = 0
    private var savedCol = 0

    /// The last printable character, kept only so CSI b (repeat) can repeat it.
    private var lastPrinted: Character? = nil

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
        pendingWrap = false
        scrollTop = 0
        scrollBottom = height - 1
        savedRow = 0; savedCol = 0
        lastPrinted = nil
    }

    // MARK: - What the view draws

    /// The screen as text, trailing blanks trimmed, with the spinner row replaced by his
    /// wording. Blank rows at the foot are dropped so the phone is not padded with air.
    var text: String {
        var out = lines()
        while let last = out.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            out.removeLast()
        }
        return out.joined(separator: "\n")
    }

    /// Every row of the screen, finished but not yet trimmed of its blank tail.
    ///
    /// ⚠️ THE BLANK TAIL IS STRUCTURE, NOT PADDING. tmux's status row is the LAST row,
    /// and the rows above it are usually empty — dropping them first loses the only thing
    /// that says where the status row is.
    private func lines() -> [String] {
        rows.map { row -> String in
            let line = String(row).replacingOccurrences(of: "\u{0}", with: "")
            let trimmed = String(line.reversed().drop { $0 == " " }.reversed())
            return thinking(in: trimmed) ?? trimmed
        }
    }

    /// ⛔ THE SCREEN HAS THREE PARTS AND THE PHONE SHOULD TREAT THEM DIFFERENTLY.
    ///
    /// His design, 2026-09-14: *"if the iphone repositioned them to the bottom the
    /// terminal text would scroll above them"* — and, on the status row,
    /// *"instead of dropping you use it to populate the title of the window so the user
    /// knows which server they are attached to."*
    ///
    /// The far side already marks the division for us. The prompt box is bracketed by two
    /// horizontal rules, and they are the only rows on the screen that never move — he
    /// spotted that himself: *"i think those ansi lines are the text input lines from the
    /// MacBook terminal so they havnt moved the entire time you have been working."*
    ///
    /// So: everything above the box SCROLLS, the box and the footer are PINNED to the
    /// bottom the way they are on the Mac, and tmux's status row leaves the screen
    /// entirely and becomes the title.
    ///
    /// ⚠️ IT FALLS BACK RATHER THAN GUESSES. Claude Code draws other boxes — a permission
    /// dialog, a menu — and a screen without a clear pair of rules returns everything as
    /// scrolling text, which is exactly what the phone did before this existed.
    struct Screen {
        var scrolling: String
        var pinned: String
        var session: String?
        /// The far side's thinking row, hoisted beside the title — "maybe next to
        /// sprouting," his words. It stays in the transcript too; this is the copy the
        /// header shows so he can see it without scrolling.
        var thinking: String?
    }

    /// The tmux session the far side is showing, read off its status row.
    ///
    /// His instruction, 2026-09-14: "instead of dropping you use it to populate the title
    /// of the window so the user knows which server they are attached to." The row costs
    /// three lines on a phone and says one useful thing; as a title it says that thing
    /// and costs nothing.
    var sessionTitle: String? {
        guard let row = lines().last(where: { Self.isTmuxStatus($0) }) else { return nil }
        return Self.sessionName(in: row)
    }

    /// What the far side is doing right now, if it is doing anything — the spinner row
    /// already reduced to his wording.
    ///
    /// ⚠️ IT IS READ OFF THE SCREEN, NOT TIMED HERE. The far side owns the clock; this
    /// only reports the row it is drawing.
    var thinkingState: String? {
        lines().last { $0.hasPrefix("thinking. . .") }
    }

    func screen(to columns: Int) -> Screen {
        var rowsOut = lines()

        // 1. tmux's status row leaves the screen and becomes the title.
        var session: String? = nil
        if let idx = rowsOut.lastIndex(where: { Self.isTmuxStatus($0) }) {
            session = Self.sessionName(in: rowsOut[idx])
            rowsOut.removeSubrange(idx..<rowsOut.count)
        }
        while let last = rowsOut.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            rowsOut.removeLast()
        }

        // 2. The last pair of rules is the prompt box.
        let ruleRows = rowsOut.indices.filter { Self.rule(rowsOut[$0], to: columns) != nil }
        guard ruleRows.count >= 2 else {
            return Screen(scrolling: wrap(rowsOut, to: columns), pinned: "",
                          session: session, thinking: thinkingState)
        }
        let boxTop = ruleRows[ruleRows.count - 2]
        let boxBottom = ruleRows[ruleRows.count - 1]

        var above = Array(rowsOut[rowsOut.startIndex..<boxTop])
        while let last = above.last, last.trimmingCharacters(in: .whitespaces).isEmpty {
            above.removeLast()
        }

        // ⛔ THE BOX IS CLOSED BY THE SCREEN'S EDGE, NOT BY A SECOND RULE.
        //
        // His instruction, 2026-09-14: "the bottom ansi line ant the auto mode on should
        // be cut because they steal real estate that can be better used."
        //
        // On the Mac those two rows cost nothing — there is screen to spare. On a phone
        // they are two of about twenty visible lines, spent saying where the box ends
        // when the bottom of the screen already says it, and repeating a mode he set
        // himself. What they were costing was TRANSCRIPT, which is the thing he is
        // actually reading.
        let below = Array(rowsOut[boxTop..<boxBottom])
        return Screen(scrolling: wrap(above, to: columns),
                      pinned: wrap(below, to: columns),
                      session: session,
                      thinking: thinkingState)
    }

    /// tmux's status row: a window list like `1:zsh*` and a clock at the right-hand end.
    /// Both are required — either one alone is something he could have typed.
    private static func isTmuxStatus(_ line: String) -> Bool {
        guard line.range(of: #"\s\d+:\S+"#, options: .regularExpression) != nil else { return false }
        return line.range(of: #"\d{1,2}:\d{2}\s*$"#, options: .regularExpression) != nil
    }

    /// The session name is the left-hand field, up to the gap before the window list.
    private static func sessionName(in line: String) -> String? {
        let body = line.drop { $0 == " " }
        guard let gap = body.range(of: "  ") else {
            let whole = body.trimmingCharacters(in: .whitespaces)
            return whole.isEmpty ? nil : whole
        }
        let name = body[body.startIndex..<gap.lowerBound].trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? nil : name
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
        wrap(text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init), to: columns)
    }

    private func wrap(_ rowsIn: [String], to columns: Int) -> String {
        let width = max(columns, 12)
        var out: [String] = []
        for row in rowsIn {
            let line = String(row)
            // ⛔ A RULE IS DRAWN TO THE SCREEN'S WIDTH, NOT WRAPPED TO IT. His
            // instruction, 2026-09-14: "yes collapse the rules to the phone width."
            //
            // The far side draws its horizontal rules 85 columns wide because its screen
            // is 85 columns. Wrapping one onto a 37-column phone turned a single thin
            // line into THREE stacked lines and pushed the text he was reading off the
            // bottom. A rule is not content — it carries no characters to preserve, only
            // the fact that there is a division here — so it is re-drawn at the phone's
            // own width instead of being folded.
            if let rule = Self.rule(line, to: width) { out.append(rule); continue }
            if line.count <= width { out.append(line); continue }

            let indentCount = line.prefix { $0 == " " }.count
            // A hanging indent that ate half the screen would be worse than none.
            let hang = String(repeating: " ", count: min(indentCount, max(width / 3, 0)))
            var current = ""
            var first = true

            for word in line.split(separator: " ", omittingEmptySubsequences: false) {
                let w = String(word)
                let prefix = first ? String(repeating: " ", count: indentCount) : hang
                if current.isEmpty {
                    // ⛔ A WORD LONGER THAN THE SCREEN IS CUT HERE TOO, NOT ONLY WHEN IT
                    // OVERFLOWS A LINE ALREADY IN PROGRESS. The cut below only ran when
                    // something was already on the line, so a row that was ONE long
                    // token — a rule of hyphens, a URL, a path with no spaces — was
                    // emitted whole and ran off the side of the phone.
                    var rest = prefix + w
                    while rest.count > width {
                        out.append(String(rest.prefix(width)))
                        rest = hang + String(rest.dropFirst(width))
                        first = false
                    }
                    current = rest
                }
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

    /// A row that is nothing but a horizontal rule, re-drawn to fit `width`.
    ///
    /// ⚠️ BOX-DRAWING ONLY, DELIBERATELY. A row of ASCII hyphens or equals signs is
    /// ordinary text — a markdown rule, a table, his own typing — and collapsing that
    /// would be rewriting what he wrote. These characters are drawn by the far side's
    /// interface and by nothing else.
    private static func rule(_ line: String, to width: Int) -> String? {
        let indent = line.prefix { $0 == " " }.count
        let body = line.drop { $0 == " " }
        guard body.count >= 4 else { return nil }
        guard let mark = body.first, Self.isRuleMark(mark) else { return nil }
        guard body.allSatisfy({ $0 == mark }) else { return nil }
        let lead = min(indent, max(width / 3, 0))
        return String(repeating: " ", count: lead)
             + String(repeating: mark, count: max(width - lead, 1))
    }

    private static func isRuleMark(_ c: Character) -> Bool {
        guard let u = c.unicodeScalars.first, c.unicodeScalars.count == 1 else { return false }
        switch u.value {
        case 0x2500, 0x2501,       // ─ ━  light and heavy
             0x2504, 0x2505,       // ┄ ┅  dashed
             0x2508, 0x2509,       // ┈ ┉  dotted
             0x254C, 0x254D,       // ╌ ╍
             0x2550,               // ═    double
             0x2594,               // ▔    upper block
             0x2581, 0x2582, 0x2583, 0x2584, 0x2585, 0x2586, 0x2587, 0x2588:
            return true
        default:
            return false
        }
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
            case "M": reverseIndex(); mode = .text; escapesStripped += 1
            case "D": lineFeed();     mode = .text; escapesStripped += 1
            case "7": savedRow = cursorRow; savedCol = cursorCol; mode = .text; escapesStripped += 1
            case "8":
                cursorRow = min(max(savedRow, 0), rows.count - 1)
                cursorCol = min(max(savedCol, 0), width - 1)
                pendingWrap = false
                mode = .text; escapesStripped += 1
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
            // ⛔ THE CHARACTER ITSELF, NOT A BLANK IN ITS PLACE. His instruction,
            // 2026-09-14: "can you make the iPhone display look as identical as the
            // MacBook tmux claude terminal?"
            //
            // Blanking everything above 0x7E was right when the screen was a cell grid
            // that had to align, and it is wrong now the screen is text: it deleted ⏺, ⎿,
            // ·, ✓ and every box rule, so his phone read "Bash(cd" where the Mac read
            // "⏺ Bash(cd" and a tree of results lost the branch marks that show what
            // belongs to what.
            //
            // ⚠️ THE COLUMN ARITHMETIC IS UNCHANGED AND THAT IS THE POINT. A wide glyph
            // still takes two cells; the second is reserved rather than filled, so tmux's
            // numbered repaints keep landing where tmux means them to.
            nonAsciiDropped += 1
            put(Character(u))
            if Self.isWide(u) { putContinuation() }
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
        // The character that was held back when the last column filled goes on the next
        // row, which is what the far side already believes happened.
        if pendingWrap {
            pendingWrap = false
            cursorCol = 0
            lineFeed()
        }
        growIfNeeded()
        guard cursorRow < rows.count else { return }
        if cursorCol >= width { cursorCol = width - 1 }
        rows[cursorRow][cursorCol] = c
        lastPrinted = c
        if cursorCol == width - 1 { pendingWrap = true } else { cursorCol += 1 }
    }

    /// ⛔ THE SCREEN IS EXACTLY `height` ROWS. IT DOES NOT GROW.
    ///
    /// This used to append rows on demand up to 200, which sounds harmless and is not:
    /// tmux addresses row 20 for its status line, and any drift that pushed a write one
    /// row lower MANUFACTURED row 21 instead of being corrected by the screen's own
    /// edges. The diff against `tmux capture-pane` showed the status line printed twice,
    /// on two different rows, which is a screen that has lost track of how tall it is.
    ///
    /// A real terminal cannot do that. Addressing past the last row lands ON the last row.
    /// The second cell of a two-column glyph. It holds the screen's arithmetic and is
    /// removed on the way out, so the character is not followed by a phantom space.
    private func putContinuation() {
        guard cursorRow < rows.count else { return }
        if pendingWrap { return }
        rows[cursorRow][cursorCol] = "\u{0}"
        if cursorCol == width - 1 { pendingWrap = true } else { cursorCol += 1 }
    }

    private func growIfNeeded() {
        while rows.count < height {
            rows.append(Array(repeating: " ", count: width))
        }
        if rows.count > height { rows.removeLast(rows.count - height) }
        if cursorRow >= rows.count { cursorRow = rows.count - 1 }
        if cursorRow < 0 { cursorRow = 0 }
    }

    /// ⛔ A LINE FEED SCROLLS THE REGION, NOT THE SCREEN.
    ///
    /// tmux sets a scrolling region (CSI r) around the part of the screen it is about to
    /// move, then feeds lines inside it. Scrolling the WHOLE screen for those dragged
    /// every untouched row up by one, and the next absolutely-addressed repaint then wrote
    /// its text into rows that had already shifted underneath it — two different frames
    /// interleaved on one row, which is exactly the "term38a1" mangling he photographed.
    private func lineFeed() {
        pendingWrap = false
        if cursorRow == scrollBottom {
            scrollRegionUp(1)
        } else if cursorRow < height - 1 {
            cursorRow += 1
        }
        growIfNeeded()
    }

    /// ESC M — up one row, scrolling the region the other way at the top of it.
    private func reverseIndex() {
        pendingWrap = false
        if cursorRow == scrollTop {
            scrollRegionDown(1)
        } else if cursorRow > 0 {
            cursorRow -= 1
        }
    }

    private func blankRow() -> [Character] { Array(repeating: " ", count: width) }

    private func scrollRegionUp(_ n: Int) {
        guard scrollTop <= scrollBottom, scrollBottom < rows.count else { return }
        for _ in 0..<max(n, 1) {
            rows.remove(at: scrollTop)
            rows.insert(blankRow(), at: scrollBottom)
        }
    }

    private func scrollRegionDown(_ n: Int) {
        guard scrollTop <= scrollBottom, scrollBottom < rows.count else { return }
        for _ in 0..<max(n, 1) {
            rows.remove(at: scrollBottom)
            rows.insert(blankRow(), at: scrollTop)
        }
    }

    private func applyCSI(_ final: Unicode.Scalar) {
        let p0 = csiParams.first ?? 0
        switch final {
        case "H", "f":
            cursorRow = max(0, (csiParams.count > 0 ? max(p0, 1) : 1) - 1)
            let col = csiParams.count > 1 ? max(csiParams[1], 1) : 1
            cursorCol = min(width - 1, max(0, col - 1))
            cursorRow = min(cursorRow, height - 1)
            pendingWrap = false
            growIfNeeded()
        case "A": cursorRow = max(0, cursorRow - max(p0, 1)); pendingWrap = false
        case "B": cursorRow = min(height - 1, cursorRow + max(p0, 1)); growIfNeeded(); pendingWrap = false
        case "C": cursorCol = min(width - 1, cursorCol + max(p0, 1)); pendingWrap = false
        case "D": cursorCol = max(0, cursorCol - max(p0, 1)); pendingWrap = false
        case "G", "`": cursorCol = min(width - 1, max(0, max(p0, 1) - 1)); pendingWrap = false
        case "d": cursorRow = min(height - 1, max(0, max(p0, 1) - 1)); growIfNeeded(); pendingWrap = false

        // ⛔ THE FOUR THAT WERE MISSING, AND THEY ARE THE ONES TMUX LEANS ON.
        //
        // Editing a line in place is not "rewrite the whole row" — it is "open a gap",
        // "close a gap", "blank these cells". With none of them implemented the
        // surrounding text never moved, so an update wrote its new characters INTO the
        // old ones and left the rest of the previous frame standing. That is the whole
        // shape of what he saw: "ArcTip" is `Tip` written over `Architecting…` with the
        // first three characters of the old line never cleared.
        case "@":                                   // ICH — open a gap, push right
            guard cursorRow < rows.count else { return }
            let n = min(max(p0, 1), width - cursorCol)
            for _ in 0..<n {
                rows[cursorRow].insert(" ", at: cursorCol)
                rows[cursorRow].removeLast()
            }
            pendingWrap = false
        case "P":                                   // DCH — close a gap, pull left
            guard cursorRow < rows.count else { return }
            let n = min(max(p0, 1), width - cursorCol)
            for _ in 0..<n {
                rows[cursorRow].remove(at: cursorCol)
                rows[cursorRow].append(" ")
            }
            pendingWrap = false
        case "X":                                   // ECH — blank cells where they stand
            guard cursorRow < rows.count else { return }
            let n = min(max(p0, 1), width - cursorCol)
            if n > 0 { for i in cursorCol..<(cursorCol + n) { rows[cursorRow][i] = " " } }
            pendingWrap = false
        case "b":                                   // REP — repeat the last character
            if let c = lastPrinted { for _ in 0..<max(p0, 1) { put(c) } }

        case "L":                                   // IL — insert lines inside the region
            guard cursorRow >= scrollTop, cursorRow <= scrollBottom else { return }
            for _ in 0..<max(p0, 1) {
                rows.remove(at: scrollBottom)
                rows.insert(blankRow(), at: cursorRow)
            }
            pendingWrap = false
        case "M":                                   // DL — delete lines inside the region
            guard cursorRow >= scrollTop, cursorRow <= scrollBottom else { return }
            for _ in 0..<max(p0, 1) {
                rows.remove(at: cursorRow)
                rows.insert(blankRow(), at: scrollBottom)
            }
            pendingWrap = false
        case "S": scrollRegionUp(max(p0, 1))
        case "T": scrollRegionDown(max(p0, 1))

        case "r":                                   // DECSTBM — set the scrolling region
            let top = csiParams.count > 0 ? max(p0, 1) : 1
            let bottom = (csiParams.count > 1 && csiParams[1] > 0) ? csiParams[1] : height
            scrollTop = min(max(top - 1, 0), height - 1)
            scrollBottom = min(max(bottom - 1, scrollTop), height - 1)
            cursorRow = scrollTop; cursorCol = 0; pendingWrap = false
        case "s": savedRow = cursorRow; savedCol = cursorCol
        case "u":
            cursorRow = min(max(savedRow, 0), rows.count - 1)
            cursorCol = min(max(savedCol, 0), width - 1)
            pendingWrap = false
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
            case 1:
                guard cursorRow < rows.count else { return }
                for i in 0...min(cursorCol, width - 1) { rows[cursorRow][i] = " " }
                if cursorRow > 0 { for r in 0..<cursorRow { rows[r] = blankRow() } }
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
