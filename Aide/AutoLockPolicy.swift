//
//  AutoLockPolicy.swift
//  Lighthouse
//
//  ONE place that answers "how long does an unlock last?", because the answer is
//  now read from three call sites and this app has already been bitten twice by
//  two paths disagreeing about one rule (the contact phone number, and the ‹ ›
//  navigation that walked a different roster than the list).
//
//  Michael, 2026-08-21, on the Mac: "i dont want the mac to challenge me for a
//  fingerprint after i openend the mac app."
//
//  His threat model, in his own words, and it is a coherent one: "i keep my
//  macbook secure at all times and dont let nosy people near it. i disable sleep
//  or screensavers when plugged in because i am at home by myself and if i were
//  ever on battery i would be remote and screensavers and biometric challenges
//  would take precedence over any open app." So on battery, away from home, the
//  SYSTEM's screen lock is the perimeter and it sits outside this app entirely.
//
//  Two things this deliberately does NOT do:
//   • It does not touch iOS. His instruction was explicit — "mac only do not
//     change ios" — and a phone in a pocket is a different risk than a laptop on
//     his own desk.
//   • It does not default ON. Relaxing a lock is not something an app should do
//     to somebody silently, so the toggle ships off and he turns it on. (Standing
//     rule: auto-on behaviour is discussed, never assumed.)
//
//  It also does not disable the FIRST challenge. Opening the app still asks once.
//  What it removes is being asked AGAIN in the same session, which is the thing
//  he actually hit.
//

import Foundation

enum AutoLockPolicy {

    /// UserDefaults key for the Mac-only "stay unlocked while the app is open"
    /// toggle. `@AppStorage` is per-device local storage, not the iCloud key-value
    /// store, so switching this on the Mac cannot reach the iPhone.
    static let macStayUnlockedKey = "macStayUnlockedWhileOpen"

    /// The auto-lock window actually in force, in minutes. `0` means "do not
    /// re-lock" — the vault stays open until the app is closed or backgrounded.
    static func effectiveMinutes(setting: Int, macStayUnlocked: Bool) -> Int {
        #if os(macOS)
        return macStayUnlocked ? 0 : setting
        #else
        return setting          // iOS is untouched, by instruction.
        #endif
    }
}
