//
//  TerminalScrollback.swift
//  Lighthouse
//
//  Scrollback for the dumb terminal.
//
//  Michael, 2026-09-13: "Its not perfect but its usable if i could scroll back."
//
//  ─────────────────────────────────────────────────────────────────────────────
//  ⛔ WHY THERE IS NO LOCAL BUFFER, AND WHY THAT IS NOT LAZINESS.
//
//  A terminal normally keeps its own history: a line that scrolls off the top is
//  pushed into a buffer the terminal owns. That cannot happen here, and it was
//  CHECKED rather than assumed — `tmux show-options -g -w alternate-screen` reads
//  ON. tmux attaches on the ALTERNATE SCREEN and redraws in place, so nothing ever
//  scrolls off for this side to catch. A local buffer would be permanently empty.
//
//  tmux already holds the history — 2,784 lines at the time of writing, limit
//  100,000. Asking for them is not a workaround; it is where they are.
//  ─────────────────────────────────────────────────────────────────────────────
//
//  ⚖️ AND IT STAYS DUMB, which is his rule: "if we have to modify the server then
//  what we are doing is making our terminal 'smart' we want to keep it dumb as
//  hell." Nothing here configures anything on his Mac. It reports a WHEEL EVENT,
//  which is the plainest thing a terminal does — and it only does so because the
//  far side ASKED: tmux sends `?1000h`/`?1002h`/`?1003h` and `?1006h` on attach,
//  and `TerminalEmulator` records that request. No `set-option`, no `resize-window`,
//  no key bound, no state left behind.
//
//  ─────────────────────────────────────────────────────────────────────────────
//  🧪 MEASURED AGAINST A REAL ATTACHED CLIENT, NOT REASONED ABOUT.
//
//  A tmux client was attached over a real PTY and fed these exact bytes, with
//  `#{pane_in_mode}` and `#{scroll_position}` read back after each one. Two things
//  came out of it, and the first one killed the obvious implementation:
//
//    • ⛔ ARROW KEYS DO NOT SCROLL. In copy-mode `Up` moves the CURSOR within the
//      visible screen and only scrolls once it reaches the top — five Ups moved the
//      view zero lines. `C-Up` (scroll-up) does scroll, but a burst of them is
//      LOSSY: five sent, two applied; fifteen sent, four applied.
//    • ✅ WHEEL REPORTS ARE EXACT. tmux binds WheelUpPane to `-N 5 scroll-up`, so
//      every event moves exactly five lines, none are dropped, and the FIRST one
//      enters copy-mode by itself — no prefix key needed at all.
//
//      1 wheel-up → in_mode 1, scroll 0   (that event bought the mode)
//      4 more     → scroll 20             (5 lines each, nothing lost)
//      2 wheel-dn → scroll 10
//      q          → in_mode 0
//  ─────────────────────────────────────────────────────────────────────────────
//

import SwiftUI
#if canImport(UIKit)
import UIKit
#endif

// MARK: - The bytes, in one place

enum TmuxKey {
    /// Leave copy-mode. Valid in both the emacs and vi key tables, so it survives him
    /// changing `mode-keys`.
    static let quitCopyMode = "q"

    /// An SGR mouse report — the encoding tmux asks for with `?1006h`.
    /// Button 64 is wheel-up, 65 is wheel-down. Column and row are 1-based.
    static func wheel(up: Bool, col: Int = 1, row: Int = 1) -> String {
        "\u{1B}[<\(up ? 64 : 65);\(max(1, col));\(max(1, row))M"
    }
}

// MARK: - The controller

/// Turns a drag into wheel reports, and knows whether the screen is frozen in history.
///
/// ⚠️ IT TRACKS THE MODE ITSELF rather than reading it off the screen. tmux prints
/// `[12/2784]` in a corner while scrolling, and parsing that back out of the grid would
/// be a second source of truth free to disagree with the first. The ways in and out are
/// the methods below, so the flag cannot drift — and if it ever did, `q` in ground state
/// is harmless.
@MainActor
@Observable
final class TerminalScrollback {

    private(set) var isActive = false

    /// Lines moved since entering, for the indicator. Not authoritative — tmux's own
    /// counter is — but enough to show something is happening.
    private(set) var linesMoved = 0

    /// Wheel events actually written to the wire, and lines the gesture asked for. Two
    /// separate numbers on purpose: "the gesture is dead" and "the gesture fires and tmux
    /// ignores it" look identical from outside, and telling them apart by reasoning has
    /// already cost two builds today.
    private(set) var eventsSent = 0
    private(set) var linesRequested = 0

    /// What one wheel event is worth, from tmux's own binding:
    /// `WheelUpPane → send-keys -X -N 5 scroll-up`. Read off `list-keys`, not recalled.
    static let linesPerWheelEvent = 5

    /// A flick must not turn into a hundred events.
    private static let maxEventsPerGesture = 12

    /// Set by the view. Every byte leaves through here, so there is one path to the wire.
    var sendRaw: (String) -> Void = { _ in }

    /// Set by the view from the emulator. ⛔ NOTHING IS REPORTED WHILE THIS IS FALSE —
    /// a terminal reports the wheel only to an application that asked to hear about it.
    var farSideWantsMouse: () -> Bool = { false }

    /// Set by the view from the emulator. ⛔ THE LEAVE KEY IS NEVER SENT UNLESS THIS SAYS
    /// tmux is really in copy-mode. A local flag is a belief; this is tmux's own report,
    /// drawn on the screen it sent us.
    var farSideInCopyMode: () -> Bool = { false }

    /// Where on the screen the wheel is reported from, 1-based. A mouse report targets
    /// whatever sits under that point, which is exactly how a real wheel behaves — with
    /// one pane it is irrelevant, with a split it decides which pane moves. The middle
    /// of the screen is the honest answer to "where is he looking", where the top-left
    /// corner is just the first cell that came to mind.
    var reportPoint: () -> (col: Int, row: Int) = { (1, 1) }

    /// Whole lines of finger travel not yet worth an event, carried rather than rounded
    /// away — otherwise a slow drag scrolls nothing at all.
    private var pendingLines = 0

    var canScroll: Bool { farSideWantsMouse() }

    /// - Parameter lines: positive scrolls BACK into history, negative comes forward.
    func scroll(lines: Int) {
        guard farSideWantsMouse(), lines != 0 else { return }
        linesRequested += lines
        pendingLines += lines

        let step = Self.linesPerWheelEvent
        var events = pendingLines / step
        guard events != 0 else { return }
        pendingLines -= events * step

        events = max(-Self.maxEventsPerGesture, min(Self.maxEventsPerGesture, events))
        let up = events > 0

        // One write, not n writes. A per-event round trip is what makes a flick feel
        // like sludge, and tmux reads a burst of reports exactly the same way — which
        // is the half the arrow keys got wrong.
        let at = reportPoint()
        eventsSent += abs(events)
        sendRaw(String(repeating: TmuxKey.wheel(up: up, col: at.col, row: at.row),
                       count: abs(events)))

        // The first wheel-up is what puts tmux in copy-mode; it costs that event and
        // scrolls nothing, which is why it is not counted as movement.
        if up && !isActive {
            isActive = true
        } else {
            linesMoved += events * step
        }
    }

    /// Back to the live screen. Safe to call when not active.
    ///
    /// ⛔ FAILS SAFE IN ONE DIRECTION ONLY. If the flag says history but tmux's indicator
    /// is gone, the flag is stale — clear it and send NOTHING. The cost of not sending
    /// `q` when we should is nil: the next drag simply re-enters copy-mode. The cost of
    /// sending it when we should not is a stray character in his prompt, which is what
    /// happened on 2026-09-13 and what this guard exists to prevent.
    func end() {
        guard isActive else { return }
        isActive = false
        linesMoved = 0
        pendingLines = 0
        guard farSideInCopyMode() else { return }
        sendRaw(TmuxKey.quitCopyMode)
    }

    /// Drop the flag WITHOUT sending `q` — for when the connection is already gone and
    /// there is nothing on the other end to receive it. Carrying a stale `isActive` into
    /// the next session would leave the banner up over a live screen.
    func forgetWithoutSending() {
        isActive = false
        linesMoved = 0
        pendingLines = 0
    }

    /// ⚠️ CALLED BEFORE EVERY SEND. Typing while in copy-mode does not reach the shell —
    /// tmux eats the characters as copy-mode commands, and some of them DO things (`g`
    /// jumps to the top of the buffer). Leaving first is what keeps the composer behaving
    /// the way he described it: "i can type while your text is being echoed to the screen."
    func endBeforeSending() {
        if isActive { end() }
    }
}

// MARK: - The gesture

#if os(iOS)

/// A transparent catcher for a two-finger drag.
///
/// ⚠️ TWO FINGERS ON PURPOSE. One finger is how a person taps the screen to reach the
/// keyboard or the compose field; binding scroll to it would make every stray touch jump
/// the history. Two fingers cannot be triggered by a thumb resting on the glass.
///
/// `cancelsTouchesInView = false` so anything underneath still receives its touches. The
/// Canvas is not interactive today, and that must not be assumed true forever.
struct TwoFingerScrollCatcher: UIViewRepresentable {

    /// Height of one cell in points, so a drag of one row's height means one row and the
    /// text tracks his fingers at every size on the 16–24 ladder.
    var lineHeight: CGFloat
    var onScroll: (Int) -> Void
    var onEnded: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        let pan = UIPanGestureRecognizer(target: context.coordinator,
                                         action: #selector(Coordinator.handle(_:)))
        pan.minimumNumberOfTouches = 2
        pan.maximumNumberOfTouches = 2
        pan.cancelsTouchesInView = false
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.parent = self
    }

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }

    final class Coordinator: NSObject {
        var parent: TwoFingerScrollCatcher
        /// Points already converted into emitted lines, so the remainder carries over
        /// instead of being rounded away on every callback.
        private var consumed: CGFloat = 0

        init(parent: TwoFingerScrollCatcher) { self.parent = parent }

        @objc func handle(_ g: UIPanGestureRecognizer) {
            let step = max(parent.lineHeight, 1)
            switch g.state {
            case .began:
                consumed = 0
            case .changed:
                let y = g.translation(in: g.view).y
                let lines = Int(((y - consumed) / step).rounded(.towardZero))
                guard lines != 0 else { return }
                consumed += CGFloat(lines) * step
                // Finger DOWN reveals older text, which is a wheel-UP report.
                parent.onScroll(lines)
            case .ended, .cancelled, .failed:
                parent.onEnded()
            default:
                break
            }
        }
    }
}

#endif

#if os(iOS)

// MARK: - Guarding the session against the back-swipe

/// Turns off the navigation stack's interactive pop gesture while the terminal is live.
///
/// Michael, 2026-09-13: *"I almost swiped out of terminal back to the lighthouse."*
///
/// ⛔ THE TWO GESTURES OVERLAP AND ONE OF THEM IS DESTRUCTIVE. Scrolling happens with a
/// drag that often starts near the left edge, which is exactly where the system's
/// swipe-back lives. Popping this view tears down the SSH connection — a mis-aimed
/// finger costs him the session and everything on the screen.
///
/// ⚠️ THE BACK BUTTON IS UNTOUCHED. This removes an accidental path, not the way out.
///
/// ⚠️ AND IT IS RESTORED ON THE WAY OUT — `viewWillDisappear` puts it back unconditionally.
/// A recogniser left disabled would break swipe-back across the whole app, which is a far
/// worse bug than the one being fixed and would look nothing like this code.
struct InteractivePopGate: UIViewControllerRepresentable {

    var disabled: Bool

    func makeUIViewController(context: Context) -> Gate { Gate() }

    func updateUIViewController(_ controller: Gate, context: Context) {
        controller.apply(disabled: disabled)
    }

    final class Gate: UIViewController {
        private var disabled = false

        func apply(disabled: Bool) {
            self.disabled = disabled
            navigationController?.interactivePopGestureRecognizer?.isEnabled = !disabled
        }

        override func viewDidAppear(_ animated: Bool) {
            super.viewDidAppear(animated)
            apply(disabled: disabled)
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            navigationController?.interactivePopGestureRecognizer?.isEnabled = true
        }
    }
}

#endif
