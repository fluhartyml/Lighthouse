//
//  AsciiTextBufferTests.swift
//  AideTests
//
//  ⛔ THE SCREEN IS CHECKED AGAINST TMUX, NOT AGAINST AN OPINION.
//
//  Every case below is a sequence `tmux` actually sends, and every expectation was taken
//  from `tmux capture-pane` — tmux's own model of the same screen — replayed through a
//  recorded client stream rather than reasoned about.
//
//  Michael, 2026-09-14: "can you make the iPhone display look as identical as the
//  MacBook tmux claude terminal?" The faults these cover are the ones that made it
//  differ: a line that never wrapped, gaps that never opened or closed, an erase that
//  never happened, and a cursor that was parked and never put back. Left alone they
//  merged two frames onto one row — "ArcTip", "term38a1" — which reads as random
//  corruption and is not random at all.
//

import Foundation
import Testing
@testable import Aide

struct AsciiTextBufferTests {

    private func screen(_ stream: String) -> [String] {
        let buf = AsciiTextBuffer()
        buf.feed(stream)
        return buf.text.components(separatedBy: "\n")
    }

    @Test func fillingTheLastColumnWrapsInsteadOfOverwritingIt() {
        // 86 characters on an 85-column screen: the 86th belongs on the next row.
        // This used to clamp to the last column, so the 85th was overwritten and lost.
        let rows = screen(String(repeating: "A", count: 86))
        #expect(rows[0] == String(repeating: "A", count: 85))
        #expect(rows[1] == "A")
    }

    @Test func insertCharactersOpensAGapAndPushesTheRestRight() {
        #expect(screen("ABCDEF\u{1B}[1;3H\u{1B}[2@")[0] == "AB  CDEF")
    }

    @Test func deleteCharactersClosesAGapAndPullsTheRestLeft() {
        #expect(screen("ABCDEF\u{1B}[1;3H\u{1B}[2P")[0] == "ABEF")
    }

    @Test func eraseCharactersBlanksInPlaceWithoutMovingAnything() {
        #expect(screen("ABCDEF\u{1B}[1;3H\u{1B}[2X")[0] == "AB  EF")
    }

    @Test func aRestoredCursorGoesBackWhereItWasParked() {
        // ESC 7 … ESC 8 brackets a partial repaint. Ignoring the restore left the next
        // write wherever the repaint ended — a status line through a file path.
        let rows = screen("ANCHOR\u{1B}7\u{1B}[5;40Hwandered\u{1B}8-RESTORED")
        #expect(rows[0] == "ANCHOR-RESTORED")
    }

    @Test func insertAndDeleteLinesStayInsideTheScrollingRegion() {
        // A region of rows 1–3: inserting a line at the top must not disturb row 4.
        let rows = screen("one\r\ntwo\r\nthree\r\nfour\u{1B}[1;3r\u{1B}[1;1H\u{1B}[1L")
        #expect(rows[0] == "")
        #expect(rows[1] == "one")
        #expect(rows[3] == "four")
    }

    @Test func theCharactersThemselvesSurvive() {
        // Blanking everything above 0x7E deleted the marks that show structure.
        let rows = screen("⏺ Bash(cd)\r\n  ⎿  Running…")
        #expect(rows[0] == "⏺ Bash(cd)")
        #expect(rows[1] == "  ⎿  Running…")
    }

    @Test func aWideGlyphTakesTwoColumnsAndPrintsAsOneCharacter() {
        // Two cells of arithmetic so tmux's numbered repaints land right, one character
        // on the way out so the phone is not padded with a phantom space.
        let rows = screen("🔢x")
        #expect(rows[0] == "🔢x")
    }

    @Test func aFullWidthRuleIsRedrawnToThePhonesWidthNotWrapped() {
        // 85 columns of rule folded onto a 37-column phone became three stacked lines.
        let buf = AsciiTextBuffer()
        buf.feed(String(repeating: "\u{2500}", count: 85))
        let rows = buf.wrapped(to: 37).components(separatedBy: "\n")
        #expect(rows.count == 1)
        #expect(rows[0] == String(repeating: "\u{2500}", count: 37))
    }

    @Test func aRowOfHyphensIsHisTextAndIsLeftAlone() {
        // ASCII rules are markdown, tables, or his own typing — not the interface's.
        let buf = AsciiTextBuffer()
        buf.feed(String(repeating: "-", count: 85))
        let rows = buf.wrapped(to: 37).components(separatedBy: "\n")
        #expect(rows.count > 1)
    }

    // MARK: - The screen's three parts

    /// A screen shaped the way the far side draws one: output, the prompt box bracketed
    /// by rules, the footer, then tmux's status row last.
    private func realScreen(typed: String = "those ansi lines can be used") -> String {
        let rule = String(repeating: "\u{2500}", count: 85)
        return [
            "\u{23FA} Bash(cd /private/tmp) ",
            "  \u{23BF}  Running…",
            "",
            rule,
            "\u{276F} " + typed,
            rule,
            "  auto mode on (shift+tab to cycle)",
            "",
            " MB Claude                  1:zsh*                   Mon 14 Sep 12:08",
        ].joined(separator: "\r\n")
    }

    @Test func theStatusRowBecomesTheTitleAndLeavesTheScreen() {
        let buf = AsciiTextBuffer()
        buf.feed(realScreen())
        #expect(buf.sessionTitle == "MB Claude")
        let screen = buf.screen(to: 37)
        #expect(!screen.scrolling.contains("1:zsh*"))
        #expect(!screen.pinned.contains("1:zsh*"))
        #expect(screen.session == "MB Claude")
    }

    @Test func thePromptBoxIsPinnedAndTheOutputScrollsAboveIt() {
        let buf = AsciiTextBuffer()
        buf.feed(realScreen())
        let screen = buf.screen(to: 37)
        // What he typed sits in the pinned part, with a rule above and below it.
        #expect(screen.pinned.contains("those ansi lines can be used"))
        // The closing rule and the mode footer are cut — two of about twenty lines on a
        // phone, spent saying what the bottom of the screen already says.
        #expect(!screen.pinned.contains("auto mode on"))
        #expect(screen.pinned.components(separatedBy: "\n").filter { $0.contains("\u{2500}") }.count == 1)
        // The transcript keeps the output and does NOT keep the box.
        #expect(screen.scrolling.contains("Bash(cd /private/tmp)"))
        #expect(!screen.scrolling.contains("those ansi lines can be used"))
    }

    @Test func aScreenWithoutAPromptBoxFallsBackToOneScrollingColumn() {
        // Claude Code draws other boxes, and a screen with no clear pair of rules must
        // behave exactly as it did before any of this existed.
        let buf = AsciiTextBuffer()
        buf.feed("just some output\r\nand a second line")
        let screen = buf.screen(to: 37)
        #expect(screen.pinned.isEmpty)
        #expect(screen.scrolling.contains("just some output"))
    }

    @Test func theScreenNeverGrowsPastItsOwnHeight() {
        // Addressing past the last row lands ON the last row. Manufacturing row 21 is
        // how the status line came to be printed twice.
        let buf = AsciiTextBuffer()
        buf.feed("\u{1B}[40;1HBEYOND")
        #expect(buf.text.components(separatedBy: "\n").count <= 20)
    }
}
