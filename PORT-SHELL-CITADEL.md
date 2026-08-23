# Porting Shell Citadel into Lighthouse

Michael, 2026-08-23: *"we port shell citadel into the lighthouse"* → *"then make the light
house my version of your apartment."*

**Why, in one line:** if the terminal lives inside the app that holds the photos, handing Claude
a photo needs no App Intent, no `shortcuts run`, no folder scoping and no drawer key. It reads
its own store.

**Copy, do not move.** Shell Citadel stays intact as its own project. It is the one app of his a
stranger could use today, and until he says otherwise it is still a product. Nothing in this
document deletes anything.

---

## ⚠️ THE TWO FINDINGS FROM RECONNAISSANCE

### 1. The Mac build cannot open a socket — and it would not fail at build time

`ENABLE_APP_SANDBOX = YES` on Lighthouse, and the entitlements file has
`com.apple.security.network.server` (the Pebble ring's webhook receiver) but **NOT
`com.apple.security.network.client`.**

Under App Sandbox, *outgoing* connections need `network.client`. CloudKit works without it
because it goes through a system daemon; a raw SSH socket does not.

**Why this matters more than it sounds:** it compiles green. It fails at runtime, and it fails
as a *connection* error — "could not reach the Mac" — which reads exactly like the Mac being
asleep or Remote Login being off. That is an hour of chasing the wrong thing.

### 2. Everything else lines up better than expected

- **Citadel 0.12.1 supports macOS 14+ and iOS 17+.** Lighthouse's floor is 27 on both, so the
  dependency is valid on both platforms. Checked in the package's own `Package.swift`, not
  assumed.
- **Lighthouse uses synchronized folders** (`PBXFileSystemSynchronizedRootGroup`), same as Shell
  Citadel — so source files dropped into `Aide/Aide/` are picked up with **no project edit**.
- **Shell Citadel is only 1,642 lines across 13 files**, and just two of them touch UIKit.

---

## The chunks

Each ends with something that builds and, where possible, something he can hold.

### Chunk 1 — the ground it stands on  ⟵ START HERE
Nothing of Shell Citadel's code yet. Only the three things that must be true first:

1. **Citadel 0.12.1, Exact** added to the Aide target.
2. **`com.apple.security.network.client`** added to `Aide.entitlements`.
3. **`NSLocalNetworkUsageDescription` + `NSBonjourServices` (`_ssh._tcp`)** — iOS refuses the
   connection outright without the first, and `.local` names need the second.

**Done when:** both platforms build green with Citadel linked and nothing else changed.

**⚠️ Item 1 is an Xcode UI flow and it is HIS.** He hand-built the Shell Citadel project himself
and was right to; a hand-edited `.pbxproj` is the fragile step. It is four clicks he has already
done once. Items 2 and 3 are text and are Claude's.

### Chunk 2 — the transport, unchanged
Copy the pure logic, no UI: `SSHSession`, `Connection`, `CredentialStore`, `HostKeyTrust`,
`VoiceMark`, `Diagnosis`, `TranscriptLine`. Rename nothing that does not have to change.

**Watch for:** name collisions with 88 existing Lighthouse files, and the Keychain service
string — a different bundle ID means credentials do not carry over and he re-enters the password
once. That is correct, not a bug.

**Done when:** both platforms build green.

### Chunk 3 — the room
`TerminalView`, `SettingsView`, `CommandField`.

**The one real piece of work:** `CommandField` is a `UIViewRepresentable` over `UITextField`,
written specifically to defeat smart punctuation. On macOS it needs either an `NSTextField`
sibling or a plain SwiftUI `TextField` — the smart-punctuation problem is an iOS keyboard
problem and does not exist on a Mac keyboard, so a `#if os(macOS)` plain field is honest rather
than a compromise.

**Done when:** he can connect and run a command from inside Lighthouse.

### Chunk 4 — the door  ✅ DONE 2026-08-23, VERIFIED ON HARDWARE
**His call:** *"Sidebar it is I suppose."* Its own Section above the folder list — NOT a Folder,
because a Folder here is a view over records and the terminal owns none. It occupies the DETAIL
pane, not a sheet, which is what makes it a room instead of a utility popup.
**✅ He tapped it, configured it, connected, and typed to this session from Lighthouse at 13:47.**
Commits `ef6ae6e` (the room) + `3aa39c7` (the fix below).
**⚠️ The bug worth keeping:** the first cut made the row a `Button`, and a Button inside a
`List(selection:)` never fires on iOS — the list eats the tap, and the row had no tag the
selection could match. Replaced with a tagged row + a `SidebarDestination` enum, which also
buys the highlight a Button could never have.
**Still open, his call:** the terminal is NOT behind the vault lock.

Where it lives in the app. **A product decision, his, not mine** — a folder, a tab, a room. It
is the front door of the apartment, not a utility screen.

### Chunk 5 — the reason all of this happened
Hand a photo from the vault to the session. Pick a photo in Lighthouse, and its path arrives in
the transcript so Claude can read it. **This is the chunk the port exists for.**

**🔑 THE FOLDER ALREADY EXISTS — he made it himself, 2026-08-23:** *"i addded an images foder in
lighthouse called claudes library."* **Its name is `Claudes Library`** — use that exact string,
it is his and it is user-facing.

**⚠️ AND HE CORRECTED WHAT IT IS FOR, the same hour — read this before designing around it:**

> *"i want you to have accesss to all photos, all dates, and all notes. i just made that claudes
> images so i can save relivant photos and screenshots there without having to heart them and
> they get lost in the noise"*

**The folder is a CURATION boundary, not a permission boundary.** I had built an argument that
one folder would keep everything else invisible *by construction* — the strongest form of the
guarantee. **That is not what he wants and it is not what the folder is.** He is solving
signal-to-noise: favouriting a photo buries it among thousands of favourites, so a dedicated
folder is an editorial act, not a lock.

**The right analogy, and one he already understands: Claudes Library is his Red band.** The hot
set, known without being asked for. Everything else — all photos, all dates, all notes — is
Yellow: available on demand when the topic comes up. Same two-tier shape as the Mind.

**⚠️ The consequence, stated once so it is never inherited silently.** With all photos, dates and
notes reachable, the intent surface is the whole vault, and an App Intent has no key — anything
that can run a Shortcut reaches all of it. **On this build that is his decision and it is fine**,
because it is his personal Swiss army knife on his own devices. **The lighter App Store version
must decide this in the open, for itself**, where the vault belongs to a stranger. See Part Two.

---

## Open, and not to be assumed

- **Does Shell Citadel still ship separately?** Undecided. Nothing here forecloses it.
- **The privacy sentence changes.** Shell Citadel's is *no internet, no account, no server*.
  Lighthouse has CloudKit and a live vault. The merged app's story has to be **stated
  deliberately**, not inherited from either parent.
- **This build is his Swiss army knife**, not the App Store version — so nothing here needs to
  be defensible to a reviewer. The lighter version is a later, separate act of choosing which
  blade is the product.

---

# PART TWO — the intent surface

Michael, 2026-08-23, minutes after the port was scoped:

> *"i want you to also add all app intents so siri can use the lighthouse and api's so you can
> access 100% of the lighthouse"*

**Both doors, and "all" is the word he used.** Not a starter intent, not a representative
sample. Per his standing rule, no preemptive v1.0-subset splits — the full vocabulary gets
captured here and the cutting, if any, is a later deliberate act.

## Why this is a bigger job than it sounds, and worth it anyway

**Siri's door and Claude's door are the same definition.** An App Intent declared once is
reachable as a spoken Siri request, a Shortcuts action, a Spotlight result, and — from this
Mac — `shortcuts run`. One surface, four callers. That is the whole argument for App Intents
over a bespoke API, and it is why "all intents" and "an API for Claude" are not two projects.

**OS 27 hands us most of the vocabulary for free — verified in the SDK, 2026-08-23.** App
Schemas define 26 typed domains an app can declare it *implements*, and the ones that land
squarely on Lighthouse are **Notes · Reminders · Photos · Calendar · Files · Journal ·
Messages · Phone**. Conforming to a schema means the system can drive the app without knowing
anything bespoke about it. That is a typed contract — exactly the thing an API would otherwise
have to invent.

## ⚠️ THE SECURITY POSITION, WHICH MUST BE STATED AND NOT INHERITED

**An App Intent has no API key.** There is no such concept. What replaces it is that the
authentication already happened when someone unlocked the device.

**So: anything that can run a Shortcut can run any of these intents — no Face ID, no app open,
no prompt.** With "100% of Lighthouse" in scope, that means the whole vault: contacts,
documents, notes, meeting recordings and transcripts.

**On this build, that is fine and it is his call**, because this build is his personal Swiss
army knife on his own devices. **It is emphatically NOT fine by default in the lighter App
Store version**, where a stranger's vault is behind the same door. That is a decision the
lighter version has to make on its own, in the open, and it must not be inherited silently from
here.

*(This retires the earlier "write-open, read-closed" recommendation from
`Workshop/App-Intents-vs-API-DRAFT-2026-08-23.html` line 067 — that was the answer for one
narrow photo intent. It is not the answer for 100% of the vault, and pretending otherwise would
be applying a small decision to a large one.)*

## The chunks, continued

### Chunk 6 — the read surface
Intents that answer questions without changing anything: find a contact, find a note, list
today's dates, get a photo, search the vault. **Read-only first**, because a wrong read is
recoverable and a wrong write is not.

### Chunk 7 — the write surface
Add a note, add a photo, log an interaction, create a date, add to a shopping list. Each write
intent is a place a mistake becomes permanent, so each gets the same care as a migration.

### Chunk 8 — App Schema conformance
Declare the standard schemas where a Lighthouse intent genuinely IS the standard one — Notes,
Reminders, Photos, Calendar, Files, Journal. **Only where it is true.** Claiming a schema the
app does not really implement is worse than not claiming it, because the system will then route
requests the app cannot honour.

### Chunk 9 — AppShortcutsProvider
Publish them so they exist without him building a shortcut by hand. **This also settles the one
question this morning's amber doc could not:** whether an app-published App Shortcut appears in
`shortcuts list`. One command answers it the moment the first one exists.

### Chunk 10 — the Claude-facing wrapper
Whatever thin layer makes `shortcuts run` pleasant from the terminal: predictable names,
file-based input and output, and a listing of what exists. Only worth building **after** chunk 9
tells us what is actually reachable.

## Sequencing, and why this order

**Ports first (1–5), intents second (6–10).** The port is what makes the photo work today and
it is small. The intent surface is large, it touches every record type, and every write intent
is a live-vault risk. Doing the small certain thing first also means chunk 9's answer about
`shortcuts list` arrives before chunk 10 is designed around a guess.
