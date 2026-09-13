//
//  TerminalEmulator.swift
//  Lighthouse
//
//  The part that turns `[38;5;246m` and `[20;1H` into a picture.
//
//  Michael, 2026-09-13, after seeing the raw stream on his phone: "i think this is
//  called emulation, if i remember my trminal is not set to the right emulation."
//
//  He had the right word and the wrong end. `TERM` is already `xterm-256color`, which
//  is what makes the Mac EMIT those codes, and that is correct — the missing piece was
//  always on this side. A terminal emulator is a screen of cells plus a cursor plus a
//  parser that moves one and writes the other. Without it you see the instructions
//  instead of the result.
//
//  ─────────────────────────────────────────────────────────────────────────────
//  WHAT THIS IS NOT. It is not a complete VT100/xterm. It handles what tmux and a
//  full-screen Swift TUI actually emit: absolute and relative cursor moves, erase to
//  end of line and screen, SGR colour and attributes, scroll regions, line and
//  character insert/delete, and the alternate screen. Sixel, mouse reporting,
//  double-width characters and character sets are deliberately absent.
//
//  ⚠️ IT IS A GRID, NOT A TRANSCRIPT. A terminal has no history here — tmux keeps
//  that, and asking it to redraw is what a real terminal does. Scrollback in the phone
//  view would fight the redraw rather than extend it.
//  ─────────────────────────────────────────────────────────────────────────────
//

import Foundation
import SwiftUI

// MARK: - Colour

/// A cell colour. Kept as an INDEX rather than a resolved `Color` so the palette can
/// change without rewriting the screen, and so the default is genuinely "whatever the
/// view decides" rather than a hardcoded green.
enum TerminalColor: Equatable {
    case `default`
    case indexed(Int)          // 0–255, the xterm cube
    case rgb(UInt8, UInt8, UInt8)
}

struct TerminalStyle: Equatable {
    var fg: TerminalColor = .default
    var bg: TerminalColor = .default
    var bold = false
    var faint = false
    var italic = false
    var underline = false
    var inverse = false

    static let plain = TerminalStyle()
}

struct TerminalCell: Equatable {
    var ch: Character = " "
    var style: TerminalStyle = .plain

    static let blank = TerminalCell()
}

// MARK: - The emulator

@MainActor
@Observable
final class TerminalEmulator {

    private(set) var rows: Int
    private(set) var cols: Int

    /// The visible grid. Row-major, always exactly `rows` × `cols`.
    private(set) var grid: [[TerminalCell]]

    private(set) var cursorRow = 0
    private(set) var cursorCol = 0
    private(set) var cursorVisible = true

    /// Bumped on every change so SwiftUI has one cheap thing to observe instead of
    /// diffing a two-thousand-cell array.
    private(set) var revision = 0

    /// Cursor moves that pointed outside this grid. See the note at `case "H"`.
    private(set) var outOfRangeMoves = 0

    private var style = TerminalStyle.plain
    private var savedCursor: (row: Int, col: Int)?

    /// The DECSTBM scroll region, inclusive. tmux sets this constantly.
    private var scrollTop = 0
    private var scrollBottom: Int

    /// True once the far side has asked for mouse events, and for the SGR encoding.
    /// Both are read before anything is ever reported back up the channel.
    private(set) var mouseReporting = false
    private(set) var mouseSGR = false

    /// Set when the far side switches to the alternate screen (`?1049h`) — tmux and
    /// any full-screen program do this immediately. The primary screen is kept so
    /// leaving the alternate one restores what was underneath, which is what makes
    /// quitting an editor put the shell back.
    private var alternate = false
    private var primaryGrid: [[TerminalCell]]?
    private var primaryCursor: (row: Int, col: Int)?

    // Parser state
    private enum ParseState { case ground, escape, csi, osc, charset }
    private var state: ParseState = .ground
    private var csiBuffer = ""
    private var oscBuffer = ""
    /// True when an ESC has been seen inside an OSC and we are waiting to see whether
    /// the next character is the backslash that makes it a String Terminator.
    private var oscPendingEscape = false

    init(rows: Int = 24, cols: Int = 80) {
        self.rows = rows
        self.cols = cols
        self.scrollBottom = rows - 1
        self.grid = Array(repeating: Array(repeating: .blank, count: cols), count: rows)
    }

    /// How many cells hold something other than a space.
    ///
    /// A diagnostic, and a load-bearing one: "no text on screen" with 54,650 characters
    /// received has exactly two remaining explanations — the parser consumed everything
    /// and wrote nothing, or it wrote a grid the view is failing to draw. This number
    /// separates them, and nothing else on the phone can.
    var nonBlankCells: Int {
        grid.reduce(0) { $0 + $1.reduce(0) { $0 + ($1.ch == " " ? 0 : 1) } }
    }

    /// Reset the out-of-range tally after a resize, so the number describes the CURRENT
    /// geometry rather than accumulating across every size it has ever been.
    func clearOutOfRange() { outOfRangeMoves = 0 }

    /// True when tmux's copy-mode position indicator — `[12/2784]` — is on the screen.
    ///
    /// ⛔ THIS EXISTS BECAUSE TRACKING THE MODE LOCALLY DRIFTED, AND THE DRIFT WAS VISIBLE
    /// IN HIS TYPING. The app believed it was in history, sent the leave-history key `q`
    /// on his next message, and tmux was not in copy-mode — so the `q` landed in the
    /// prompt. His message arrived as `q[18:19 LH 103] It got weird text layout`.
    ///
    /// tmux draws this indicator at the TOP-RIGHT of the pane the whole time copy-mode is
    /// active, and updates it on every scroll — verified against a live client, which
    /// answered `[0/278]` on entry and `[1/278]`, `[2/278]`, `[3/278]` as it moved.
    ///
    /// ⚠️ ONLY THE TOP ROW'S TRAILING TOKEN IS CONSIDERED, and it must match end to end.
    /// Scanning the whole grid would match ordinary text — a diff hunk, a fraction, a
    /// ratio in someone's output — and a false positive here sends a keystroke into his
    /// shell, which is the exact failure being fixed.
    var copyModeIndicatorVisible: Bool {
        guard let first = grid.first else { return false }
        let trailing = String(first.map { $0.ch })
            .replacingOccurrences(of: "\0", with: " ")
            .trimmingCharacters(in: .whitespaces)
            .split(separator: " ")
            .last
            .map(String.init) ?? ""
        guard trailing.hasPrefix("["), trailing.hasSuffix("]") else { return false }
        let inner = trailing.dropFirst().dropLast().split(separator: "/", omittingEmptySubsequences: false)
        guard inner.count == 2 else { return false }
        return inner.allSatisfy { !$0.isEmpty && $0.allSatisfy(\.isNumber) }
    }

    // MARK: - Feeding

    /// ─────────────────────────────────────────────────────────────────────────────
    /// ⛔ SCALARS, NOT CHARACTERS — AND THIS WAS THE BUG THAT RUINED THE SCREEN.
    ///
    /// `for ch in text` walks GRAPHEME CLUSTERS, and Swift treats **"\r\n" as ONE
    /// Character**. So a CRLF matched neither `case "\r"` nor `case "\n"`, fell through
    /// to `default`, passed the printable guard (the cluster is not `isASCII`) and was
    /// PUT INTO A CELL as if it were a letter.
    ///
    /// Every CRLF in the stream therefore did nothing: the cursor never moved down, and
    /// tmux went on addressing rows that this side had never reached. That is the whole
    /// of what Michael was seeing — blocks of text repeated a few rows apart, the status
    /// bar drawn twice, the spinner landing on top of a sentence. Not size, not wrapping,
    /// not glyph substitution.
    ///
    /// 🧪 HOW IT WAS FOUND, because reasoning had already produced three wrong answers:
    /// the same captured tmux stream was fed to this emulator and to `pyte`, a reference
    /// VT emulator, and the prefix length was bisected to the first byte at which the two
    /// screens disagreed. At that byte the reference cursor was on row 14 and this one was
    /// on row 2, with a run of `ESC[K \r\n` in between. The instrument named the line;
    /// no amount of reading the code had.
    ///
    /// ⚠️ It was INTERMITTENT in the worst way: when a `\r` ended one read and the `\n`
    /// began the next, they arrived as separate Characters and worked perfectly. The bug
    /// came and went with network packet boundaries.
    /// ─────────────────────────────────────────────────────────────────────────────
    func feed(_ text: String) {
        for scalar in text.unicodeScalars { consume(Character(scalar)) }
        revision &+= 1
    }

    func reset() {
        grid = Array(repeating: Array(repeating: .blank, count: cols), count: rows)
        cursorRow = 0; cursorCol = 0
        style = .plain
        scrollTop = 0; scrollBottom = rows - 1
        alternate = false; primaryGrid = nil; primaryCursor = nil
        state = .ground; csiBuffer = ""; oscBuffer = ""; oscPendingEscape = false
        // ⛔ A NEW SESSION HAS NOT ASKED FOR MOUSE EVENTS YET. Carrying these across a
        // reconnect would report a wheel into a channel whose far side never requested
        // it — the same class of fault as the stale copy-mode flag.
        mouseReporting = false; mouseSGR = false
        outOfRangeMoves = 0
        revision &+= 1
    }

    /// Resize the grid. **The old contents are discarded, deliberately.**
    ///
    /// ⛔ DO NOT "PRESERVE WHAT FITS". The first version copied cells across by index and
    /// it looked reasonable for about a minute: text laid out for 32 columns stayed
    /// sitting in a 29-column grid, so old lines survived alongside new ones and tmux's
    /// status bar appeared split — an "M" stranded at the end of one row and "B Claude"
    /// starting the next.
    ///
    /// A terminal is not a document. The far side owns the screen, gets SIGWINCH from
    /// the resize we just sent it, and repaints everything. Anything kept here is by
    /// definition laid out for a width that no longer exists, and it cannot be reflowed
    /// because the line breaks were the far side's decision, not ours. A blank frame
    /// before the repaint is the correct cost.
    func resize(rows newRows: Int, cols newCols: Int) {
        guard newRows > 0, newCols > 0, newRows != rows || newCols != cols else { return }
        grid = Array(repeating: Array(repeating: TerminalCell.blank, count: newCols),
                     count: newRows)
        if alternate { primaryGrid = nil; primaryCursor = nil }
        rows = newRows; cols = newCols
        scrollTop = 0; scrollBottom = newRows - 1
        cursorRow = min(cursorRow, newRows - 1)
        cursorCol = min(cursorCol, newCols - 1)
        revision &+= 1
    }

    // MARK: - The parser

    private func consume(_ ch: Character) {
        switch state {
        case .ground:  ground(ch)
        case .escape:  escape(ch)
        case .csi:     csi(ch)
        case .osc:     osc(ch)
        case .charset: state = .ground          // ESC ( X and friends — consumed, ignored
        }
    }

    private func ground(_ ch: Character) {
        switch ch {
        case "\u{1B}": state = .escape; csiBuffer = ""
        case "\r":     cursorCol = 0
        case "\n":     lineFeed()
        case "\u{08}": cursorCol = max(0, cursorCol - 1)
        case "\t":     cursorCol = min(cols - 1, ((cursorCol / 8) + 1) * 8)
        case "\u{07}": break                    // bell — a phone has no business ringing
        default:
            guard !ch.isASCII || ch.asciiValue.map({ $0 >= 0x20 }) ?? true else { return }
            put(ch)
        }
    }

    private func escape(_ ch: Character) {
        switch ch {
        case "[":  state = .csi; csiBuffer = ""
        case "]":  state = .osc; oscBuffer = ""
        case "(", ")", "*", "+": state = .charset
        case "7":  savedCursor = (cursorRow, cursorCol); state = .ground
        case "8":  if let s = savedCursor { cursorRow = s.row; cursorCol = s.col }; state = .ground
        case "M":  reverseLineFeed(); state = .ground
        case "D":  lineFeed(); state = .ground
        case "E":  cursorCol = 0; lineFeed(); state = .ground
        case "c":  reset(); state = .ground
        default:   state = .ground
        }
    }

    /// CSI runs until a byte in 0x40–0x7E. Everything before it is parameters.
    private func csi(_ ch: Character) {
        guard let a = ch.asciiValue else { state = .ground; return }
        if a >= 0x40 && a <= 0x7E {
            dispatchCSI(final: ch, params: csiBuffer)
            state = .ground
            csiBuffer = ""
        } else {
            csiBuffer.append(ch)
        }
    }

    /// OSC is a window title or similar, terminated by BEL **or by ST — `ESC \`**.
    ///
    /// ⛔ THIS IS THE BUG THAT ATE FOUR BUILDS. The first version returned early on ESC
    /// WITHOUT recording it, so `oscBuffer.hasSuffix(ESC)` could never be true and the ST
    /// terminator was unreachable. The parser entered OSC on the first window-title
    /// sequence and never left: every byte after it was swallowed into a string nobody
    /// read. On his phone that looked like a live connection with a permanently black
    /// screen — the counter climbing past 50,000 characters while `ink` stayed 0.
    ///
    /// Measured, not reasoned: a BEL-terminated OSC left ink 13, an ST-terminated one
    /// left ink 0. Three fixes had already been shipped on inference before that test
    /// was written, and none of them was this.
    private func osc(_ ch: Character) {
        if ch == "\u{07}" { endOSC(); return }              // BEL
        if oscPendingEscape {
            oscPendingEscape = false
            if ch == "\\" { endOSC(); return }              // ST = ESC backslash
            // An ESC inside OSC followed by anything else is malformed. Abandon the OSC
            // and let that character be read as the start of a new escape sequence,
            // rather than staying wedged — recovering beats being correct here.
            state = .escape
            oscBuffer = ""
            escape(ch)
            return
        }
        if ch == "\u{1B}" { oscPendingEscape = true; return }
        oscBuffer.append(ch)

        // ⚠️ A HARD CEILING, deliberately. No title is 4 KB. If a future stream finds
        // another way to leave this state unterminated, the parser gives up and returns
        // to drawing instead of going quiet forever. A wedged terminal is a worse
        // failure than a line of garbage.
        if oscBuffer.count > 4_096 { endOSC() }
    }

    private func endOSC() {
        state = .ground
        oscBuffer = ""
        oscPendingEscape = false
    }

    private func dispatchCSI(final: Character, params: String) {
        let priv = params.hasPrefix("?")
        let body = priv ? String(params.dropFirst()) : params
        let nums = body.split(separator: ";", omittingEmptySubsequences: false).map { Int($0) }
        func p(_ i: Int, _ fallback: Int = 1) -> Int {
            guard i < nums.count, let v = nums[i], v != 0 else { return fallback }
            return v
        }
        func p0(_ i: Int) -> Int {
            guard i < nums.count, let v = nums[i] else { return 0 }
            return v
        }

        switch final {
        case "A": cursorRow = max(scrollTop, cursorRow - p(0))
        case "B": cursorRow = min(scrollBottom, cursorRow + p(0))
        case "C": cursorCol = min(cols - 1, cursorCol + p(0))
        case "D": cursorCol = max(0, cursorCol - p(0))
        case "E": cursorRow = min(rows - 1, cursorRow + p(0)); cursorCol = 0
        case "F": cursorRow = max(0, cursorRow - p(0)); cursorCol = 0
        case "G": cursorCol = clamp(p(0) - 1, 0, cols - 1)
        case "d": cursorRow = clamp(p(0) - 1, 0, rows - 1)
        case "H", "f":
            // Count the ones that did not fit. A non-zero number here means the far side
            // is drawing for a bigger screen than this grid has — which is a SIZE
            // problem, not a parser problem, and the two are indistinguishable from the
            // outside without it.
            let wantRow = p(0) - 1, wantCol = p(1) - 1
            if wantRow > rows - 1 || wantCol > cols - 1 { outOfRangeMoves &+= 1 }
            cursorRow = clamp(wantRow, 0, rows - 1)
            cursorCol = clamp(wantCol, 0, cols - 1)
        case "J": eraseInDisplay(p0(0))
        case "K": eraseInLine(p0(0))
        case "L": insertLines(p(0))
        case "M": deleteLines(p(0))
        case "P": deleteChars(p(0))
        case "@": insertChars(p(0))
        case "X": eraseChars(p(0))
        case "S": scrollUp(p(0))
        case "T": scrollDown(p(0))
        case "m": applySGR(nums)
        case "r":
            scrollTop = clamp(p(0) - 1, 0, rows - 1)
            scrollBottom = clamp(nums.count > 1 ? p(1, rows) - 1 : rows - 1, 0, rows - 1)
            if scrollBottom <= scrollTop { scrollTop = 0; scrollBottom = rows - 1 }
            cursorRow = scrollTop; cursorCol = 0
        case "s": savedCursor = (cursorRow, cursorCol)
        case "u": if let s = savedCursor { cursorRow = s.row; cursorCol = s.col }
        case "h": setMode(nums, private: priv, on: true)
        case "l": setMode(nums, private: priv, on: false)
        default: break
        }
    }

    private func setMode(_ nums: [Int?], private priv: Bool, on: Bool) {
        guard priv else { return }
        for n in nums.compactMap({ $0 }) {
            switch n {
            case 25: cursorVisible = on
            case 1049, 1047, 47: on ? enterAlternate() : leaveAlternate()
            // MOUSE REPORTING. The far side ASKS for it — tmux with `mouse on` sends
            // ?1000h/?1002h/?1003h plus ?1006h (SGR encoding) the moment it attaches.
            // Tracking it is what makes a wheel report honest: a terminal reports the
            // wheel only to an application that asked to hear about it, and sending
            // reports to one that did not would inject junk into its input.
            case 1000, 1002, 1003: mouseReporting = on
            case 1006: mouseSGR = on
            default: break
            }
        }
    }

    // MARK: - Alternate screen

    private func enterAlternate() {
        guard !alternate else { return }
        primaryGrid = grid
        primaryCursor = (cursorRow, cursorCol)
        grid = Array(repeating: Array(repeating: .blank, count: cols), count: rows)
        cursorRow = 0; cursorCol = 0
        alternate = true
    }

    private func leaveAlternate() {
        guard alternate, let saved = primaryGrid else { return }
        grid = saved
        if let c = primaryCursor { cursorRow = min(c.row, rows - 1); cursorCol = min(c.col, cols - 1) }
        primaryGrid = nil; primaryCursor = nil
        alternate = false
    }

    // MARK: - Drawing primitives

    private func put(_ ch: Character) {
        if cursorCol >= cols { cursorCol = 0; lineFeed() }
        grid[cursorRow][cursorCol] = TerminalCell(ch: ch, style: style)
        cursorCol += 1
    }

    private func lineFeed() {
        if cursorRow == scrollBottom {
            scrollUp(1)
        } else if cursorRow < rows - 1 {
            cursorRow += 1
        }
    }

    private func reverseLineFeed() {
        if cursorRow == scrollTop { scrollDown(1) } else { cursorRow = max(0, cursorRow - 1) }
    }

    private func scrollUp(_ n: Int) {
        guard scrollBottom >= scrollTop else { return }
        for _ in 0..<n {
            grid.remove(at: scrollTop)
            grid.insert(Array(repeating: .blank, count: cols), at: scrollBottom)
        }
    }

    private func scrollDown(_ n: Int) {
        guard scrollBottom >= scrollTop else { return }
        for _ in 0..<n {
            grid.remove(at: scrollBottom)
            grid.insert(Array(repeating: .blank, count: cols), at: scrollTop)
        }
    }

    private func eraseInLine(_ mode: Int) {
        switch mode {
        case 0: for c in cursorCol..<cols { grid[cursorRow][c] = .blank }
        case 1: for c in 0...min(cursorCol, cols - 1) { grid[cursorRow][c] = .blank }
        default: grid[cursorRow] = Array(repeating: .blank, count: cols)
        }
    }

    private func eraseInDisplay(_ mode: Int) {
        switch mode {
        case 0:
            eraseInLine(0)
            if cursorRow + 1 < rows {
                for r in (cursorRow + 1)..<rows { grid[r] = Array(repeating: .blank, count: cols) }
            }
        case 1:
            eraseInLine(1)
            if cursorRow > 0 {
                for r in 0..<cursorRow { grid[r] = Array(repeating: .blank, count: cols) }
            }
        default:
            grid = Array(repeating: Array(repeating: .blank, count: cols), count: rows)
        }
    }

    private func insertLines(_ n: Int) {
        guard cursorRow >= scrollTop, cursorRow <= scrollBottom else { return }
        for _ in 0..<n {
            grid.remove(at: scrollBottom)
            grid.insert(Array(repeating: .blank, count: cols), at: cursorRow)
        }
    }

    private func deleteLines(_ n: Int) {
        guard cursorRow >= scrollTop, cursorRow <= scrollBottom else { return }
        for _ in 0..<n {
            grid.remove(at: cursorRow)
            grid.insert(Array(repeating: .blank, count: cols), at: scrollBottom)
        }
    }

    private func deleteChars(_ n: Int) {
        var row = grid[cursorRow]
        for _ in 0..<n where cursorCol < row.count {
            row.remove(at: cursorCol)
            row.append(.blank)
        }
        grid[cursorRow] = row
    }

    private func insertChars(_ n: Int) {
        var row = grid[cursorRow]
        for _ in 0..<n where cursorCol < row.count {
            row.insert(.blank, at: cursorCol)
            row.removeLast()
        }
        grid[cursorRow] = row
    }

    private func eraseChars(_ n: Int) {
        for c in cursorCol..<min(cols, cursorCol + n) { grid[cursorRow][c] = .blank }
    }

    // MARK: - SGR

    private func applySGR(_ nums: [Int?]) {
        if nums.isEmpty || (nums.count == 1 && (nums[0] == nil || nums[0] == 0)) {
            style = .plain
            return
        }
        var i = 0
        let values = nums.map { $0 ?? 0 }
        while i < values.count {
            let n = values[i]
            switch n {
            case 0:  style = .plain
            case 1:  style.bold = true
            case 2:  style.faint = true
            case 3:  style.italic = true
            case 4:  style.underline = true
            case 7:  style.inverse = true
            case 22: style.bold = false; style.faint = false
            case 23: style.italic = false
            case 24: style.underline = false
            case 27: style.inverse = false
            case 30...37:  style.fg = .indexed(n - 30)
            case 39:       style.fg = .default
            case 40...47:  style.bg = .indexed(n - 40)
            case 49:       style.bg = .default
            case 90...97:  style.fg = .indexed(n - 90 + 8)
            case 100...107: style.bg = .indexed(n - 100 + 8)
            case 38, 48:
                // 38;5;n — palette index. 38;2;r;g;b — direct colour.
                guard i + 1 < values.count else { i = values.count; break }
                let target = values[i + 1]
                if target == 5, i + 2 < values.count {
                    let c = TerminalColor.indexed(values[i + 2])
                    if n == 38 { style.fg = c } else { style.bg = c }
                    i += 2
                } else if target == 2, i + 4 < values.count {
                    let c = TerminalColor.rgb(UInt8(clamping: values[i + 2]),
                                              UInt8(clamping: values[i + 3]),
                                              UInt8(clamping: values[i + 4]))
                    if n == 38 { style.fg = c } else { style.bg = c }
                    i += 4
                }
            default: break
            }
            i += 1
        }
    }

    private func clamp(_ v: Int, _ lo: Int, _ hi: Int) -> Int { min(max(v, lo), hi) }
}

// MARK: - Palette

enum TerminalPalette {

    /// The xterm 256-colour cube, resolved on demand.
    ///
    /// Built rather than tabulated: 16 named, then a 6×6×6 cube, then 24 greys. The
    /// arithmetic IS the specification, and a 256-entry literal would be a place for a
    /// typo to hide.
    static func color(_ index: Int) -> Color {
        switch index {
        case 0:  return Color(red: 0.00, green: 0.00, blue: 0.00)
        case 1:  return Color(red: 0.80, green: 0.15, blue: 0.15)
        case 2:  return Color(red: 0.20, green: 0.75, blue: 0.25)
        case 3:  return Color(red: 0.80, green: 0.70, blue: 0.20)
        case 4:  return Color(red: 0.25, green: 0.45, blue: 0.90)
        case 5:  return Color(red: 0.75, green: 0.30, blue: 0.75)
        case 6:  return Color(red: 0.20, green: 0.75, blue: 0.75)
        case 7:  return Color(red: 0.85, green: 0.85, blue: 0.85)
        case 8:  return Color(white: 0.45)
        case 9:  return Color(red: 1.00, green: 0.35, blue: 0.35)
        case 10: return Color(red: 0.40, green: 0.95, blue: 0.45)
        case 11: return Color(red: 0.98, green: 0.90, blue: 0.35)
        case 12: return Color(red: 0.45, green: 0.65, blue: 1.00)
        case 13: return Color(red: 0.95, green: 0.50, blue: 0.95)
        case 14: return Color(red: 0.40, green: 0.95, blue: 0.95)
        case 15: return Color(white: 1.00)
        case 16...231:
            let i = index - 16
            let steps: [Double] = [0, 95, 135, 175, 215, 255].map { $0 / 255.0 }
            return Color(red: steps[(i / 36) % 6],
                         green: steps[(i / 6) % 6],
                         blue: steps[i % 6])
        case 232...255:
            let level = (8.0 + Double(index - 232) * 10.0) / 255.0
            return Color(white: level)
        default:
            return Color(white: 0.85)
        }
    }
}
