//
//  BuildStamp.swift
//  Lighthouse
//
//  ⚠️ THE VALUES BELOW ARE REWRITTEN BY `Scripts/stamp-build.sh`. Do not hand-edit them.
//
//  ─────────────────────────────────────────────────────────────────────────────
//  WHY THIS FILE EXISTS, AND WHY ITS ABSENCE WAS A FAULT
//
//  Michael, 2026-09-13, after build 87 went to his phone: "where is 87 listed in the
//  app?" It was not listed anywhere. The About sheet showed only
//  CFBundleShortVersionString — "1.0" — and the launch log printed the executable's
//  FILE MODIFICATION DATE, which is not a build number and cannot name a commit.
//
//  The repository already had the machinery: Scripts/post-commit runs
//  Scripts/stamp-build.sh after every commit, and that script fills in a
//  BuildStamp.swift IF THE PROJECT HAS ONE. This project did not, so the stamp had
//  nowhere to land and the standard was silently half-applied — the number went into
//  CURRENT_PROJECT_VERSION and then nothing showed it.
//
//  That is the exact shape of failure the standard was written against: a thing
//  everyone believes is happening and nothing is doing.
//
//  Michael, 2026-09-04: "you need to make sure it happens and you do not get
//  complaicent and not do it in the future" · "if you dont do it i will be so mad i
//  will stop using you forever and delete your apartment it is so serious a matter."
//
//  THE COST IT WAS WRITTEN AGAINST: an older Shell Citadel kept working hands-free on
//  his iPad for days while three iPhones could not connect at all. The difference
//  between those builds was the whole answer — and every build called itself "1.0 (1)",
//  so a full day went into guessing at a distinction the app could simply have stated.
//  → Workshop/BUILD-NUMBER-STANDARD.md
//  ─────────────────────────────────────────────────────────────────────────────
//

import Foundation

enum BuildStamp {
    /// Short SHA of HEAD when this build was stamped. "+" suffix = uncommitted changes.
    static let commit = "ac59313+"

    /// Branch HEAD was on when this build was stamped.
    static let branch = "dumb-terminal"

    /// Local time the stamp was generated — effectively the build time.
    static let built = "2026-11-24 06:56"

    /// True when this binary was never stamped. Not a missing answer — it IS the
    /// answer: this build predates stamping, so it is older than any stamped one.
    static var isStamped: Bool { commit != "unstamped" }

    /// The build number — `CURRENT_PROJECT_VERSION`, which is the git commit count.
    ///
    /// ⚠️ READ FROM THE BUNDLE, NOT STAMPED INTO THIS FILE. It is already written into
    /// the project by `Scripts/stamp-build.sh`, and a second copy here could disagree
    /// with the first. One source, so there is nothing to keep in step.
    static var number: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"
    }

    /// Marketing version, for the line a person reads.
    static var marketing: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
    }

    /// One line, readable out loud off the device — which is the requirement, not a
    /// nicety. Someone holding a phone with no Xcode must be able to say which build
    /// it is running.
    static var summary: String {
        isStamped
            ? "\(marketing) (\(number)) · \(commit) · \(built)"
            : "\(marketing) (\(number)) · unstamped"
    }
}
