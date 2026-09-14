//
//  InteractivePopGate.swift
//  Lighthouse
//
//  Split out of TerminalScrollback.swift on 2026-09-14, when the two-finger scrollback
//  was removed at his word: "i am using two fingers on my screen ... please remove it."
//
//  ⚠️ THIS TYPE HAS NOTHING TO DO WITH SCROLLBACK. It only shared a file with it. The
//  swipe-back gate is what lets the left-edge drag pop this view, and deleting the
//  scrollback file took it down with it — the build failed with "cannot find
//  'InteractivePopGate' in scope" before this file existed.
//

import SwiftUI

// ⛔ THE WHOLE TYPE IS UIKit-ONLY and the closing #endif is at the foot of this file.
// Opening a second conditional here left an unmatched terminator and the build said so:
// "Unexpected conditional compilation block terminator".
#if canImport(UIKit)
import UIKit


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
