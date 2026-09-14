//
//  Connection.swift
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
//  What the user configures, and the two ways this app can talk to a Mac.
//
//  THE TWO MODES EXIST BECAUSE THE CUSTOMER IS NOT THE AUTHOR.
//  Michael runs several Macs and a rack; he wants to attach to a session that is
//  already running. Someone who buys this has one Mac and one terminal, and asking
//  them to install tmux to answer "what's in this folder" would be absurd. So:
//
//    .direct  — run a command, read the answer. Setup is Remote Login and nothing
//               else. Output is ordinary text, so it can simply be SPOKEN — there is
//               no escape-code problem here, because there is no interactive session.
//
//    .attach  — type into a running tmux session and read a side channel. This is the
//               power path. It buys persistence across disconnects and a session
//               shared with the desktop, and it costs tmux plus some setup.
//
//  Direct is the default and the one that ships. Attach lives behind Advanced.
//
//  NO INTERNET IS REQUIRED IN EITHER MODE. There is no account, no server of ours,
//  and nothing to sign up for — the app talks to a machine the user already owns,
//  over their own network or their own VPN. That is worth protecting as a property,
//  not just a fact: nothing here should ever grow a phone-home.
//

import Foundation

/// Where a connection actually goes, flattened out of the stored profile.
///
/// Lived in `SSHSession.swift` until that file was removed on 2026-09-12, which left
/// `ConnectionProfile.destination` referring to a type that no longer existed. Restored
/// here on 2026-09-13, in the file that uses it, so removing a transport cannot take the
/// address with it again.
/// ⛔ NO VOICE PATH. It carried one until 2026-09-13: "i dont want the spoken text
/// out.txt dumber terminal only." The spoken-sentence file exists because an
/// interactive screen redraws constantly and cannot be read aloud — but that is Shell
/// Citadel's problem, and this room is a terminal. An old stored profile simply ignores
/// the key it no longer has a field for.
struct SSHDestination: Sendable, Equatable {
    var host: String
    var port: Int = 22
    var username: String
    /// The tmux session name to attach to. `tmux ls` on the Mac lists them.
    ///
    /// ⛔ NO DEFAULT SESSION NAME, AND NO PERSONAL NAMES ANYWHERE IN THIS APP.
    /// His ruling, 2026-09-14: the assistant's name must not appear in the app "because
    /// even though this app will never be published ... it doesnt contaminate the app we
    /// branch off from the lighthouse (Shell Citadel)". Lighthouse is the SOURCE that the
    /// shipping app is cut from, so a name hardcoded here is a name that ships.
    ///
    /// ⚠️ EMPTY IS ALSO THE SAFER DEFAULT. A guessed session name attaches to nothing and
    /// reports no error worth reading; a blank one is visibly incomplete and gets typed.
    var tmuxSession: String = ""
}

enum ConnectionMode: String, Codable, CaseIterable, Sendable {
    /// Run a command, read the answer. No tmux. The default.
    case direct
    /// Type into a running tmux session, read sentences from a side channel.
    case attach

    var title: String {
        switch self {
        case .direct: "Direct"
        case .attach: "Attach to session"
        }
    }

    var explanation: String {
        switch self {
        case .direct:
            "Runs a command and reads the answer back. Turn on SSH at the far end and that is the whole setup."
        case .attach:
            "Types into a session that is already running, so work survives losing the connection. Needs tmux at the far end."
        }
    }
}

/// Everything the user can set. Deliberately NOT the password — see `CredentialStore`.
struct ConnectionProfile: Codable, Equatable, Sendable, Identifiable {
    /// Stable identity, so a profile can be selected, edited and deleted without being
    /// found by name — two machines may legitimately share one.
    ///
    /// Added 2026-09-13 with the move to more than one saved connection. It is decoded
    /// with a fallback like every other field here: a profile saved before this existed
    /// simply gets a fresh id on first load rather than failing to decode and taking his
    /// saved Mac with it.
    var id: UUID = UUID()
    // ⛔ BLANK, NOT "My Mac". His ruling, 2026-09-14: "it should be user agnostic."
    // A default that names a Mac is a default that is wrong on a Raspberry Pi — which is
    // the machine he set as the test: "i want the terminal apps to work on a raspberry pi
    // or a sever incapable of hosting a chatbot."
    var name: String = ""

    /// A hostname, a Tailscale name, a .local name, or an IP. The app does not care
    /// which, and does not need to: a LAN address and a VPN address are the same
    /// thing to SSH, which is why remote access needs no second code path.
    var host: String = ""
    var port: Int = 22
    var username: String = ""

    var mode: ConnectionMode = .direct

    /// Where commands start. Empty means the account's home directory, which is
    /// where a fresh SSH shell lands on its own.
    ///
    /// This exists because Direct mode runs every command in a NEW shell, so `cd`
    /// would otherwise evaporate the moment the command ends — type `cd Documents`,
    /// then `ls`, and you are back home wondering why. The app tracks the directory
    /// itself and starts each command there.
    var startingDirectory: String = ""

    // MARK: Advanced — attach mode only

    /// The tmux session to type into. `tmux ls` on the Mac lists these.
    ///
    /// ⛔ Blank by default — see SSHDestination.tmuxSession. No personal names in the app.
    var tmuxSession: String = ""

    /// Prefix each sent message with the time, the app tag and the build number.
    ///
    /// Ported from Shell Citadel at his request, 2026-09-13: "the time stamp toggle is
    /// from SC it tells you the time the app using and the app build version (87) in
    /// thid case." It is what produces the `[07:11 SC 100]` markers in the capture log,
    /// and the Lighthouse form is `[11:52 LH 88]`.
    ///
    /// ⚠️ IT MATTERS MORE THAN IT LOOKS. When he reports a bug from the phone, the
    /// message itself names the build that produced it — so the first question after
    /// every report, "which build is this?", is already answered in the report. That is
    /// the build-number-names-the-commit rule applied to the conversation.
    ///
    /// ⚠️ OFF BY DEFAULT. A timestamp typed at a plain shell prompt is garbage on the
    /// command line, and a stamp is only wanted when something on the other end reads
    /// it. Shell Citadel defaults it off for the same reason.
    var stampMessages: Bool = false

    /// Ask tmux to follow THIS client's size instead of the smallest attached one.
    ///
    /// His principle, 2026-09-13: "its control we need to keep control of the app so it
    /// does what we want it to do" / "micro manage the app."
    ///
    /// ⚠️ THE DEFAULT IS THE POINT. tmux sizes a window to the SMALLEST attached client,
    /// so a phone and a Mac negotiate behind us and neither gets what it asked for. This
    /// sets `window-size latest` on attach, which hands the decision to whichever client
    /// was last active — the phone, while he is holding it.
    ///
    /// ⛔ OFF BY DEFAULT, because it changes an option on HIS running session and shrinks
    /// the Mac window he is sitting in front of. An earlier build did it silently and it
    /// was removed the same morning — "screen sixe does not matter yet". A toggle is the
    /// difference between the app deciding and him deciding.
    var claimWindowSize: Bool = false


    // MARK: - Decoding that survives the model growing
    //
    // Swift's synthesised decoder requires EVERY key to be present, even one with a
    // default value. So adding a single property to this struct makes every stored
    // profile fail to decode — and because the call site uses `try?`, it fails
    // SILENTLY and the user's settings reset to blank. That is exactly what happened
    // when `startingDirectory` was added: Michael's saved Mac vanished.
    //
    // decodeIfPresent with a fallback per field means an old profile still loads and
    // simply picks up defaults for anything it predates. Losing a user's typed
    // settings to a code change is not an acceptable failure mode.

    init() {}

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        host = try c.decodeIfPresent(String.self, forKey: .host) ?? ""
        port = try c.decodeIfPresent(Int.self, forKey: .port) ?? 22
        username = try c.decodeIfPresent(String.self, forKey: .username) ?? ""
        mode = try c.decodeIfPresent(ConnectionMode.self, forKey: .mode) ?? .direct
        startingDirectory = try c.decodeIfPresent(String.self, forKey: .startingDirectory) ?? ""
        // A profile saved before this key existed gets a BLANK session rather than a
        // guessed one. Blank is visibly incomplete; a wrong guess attaches to nothing.
        tmuxSession = try c.decodeIfPresent(String.self, forKey: .tmuxSession) ?? ""
        stampMessages = try c.decodeIfPresent(Bool.self, forKey: .stampMessages) ?? false
        claimWindowSize = try c.decodeIfPresent(Bool.self, forKey: .claimWindowSize) ?? false
    }

    var isComplete: Bool {
        !host.trimmingCharacters(in: .whitespaces).isEmpty
        && !username.trimmingCharacters(in: .whitespaces).isEmpty
        && (1...65535).contains(port)
    }

    var destination: SSHDestination {
        SSHDestination(
            host: host.trimmingCharacters(in: .whitespaces),
            port: port,
            username: username.trimmingCharacters(in: .whitespaces),
            tmuxSession: tmuxSession
        )
    }
}
