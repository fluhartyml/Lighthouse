# Lighthouse — Developer Notes

Ideas captured as Michael states them. **Recorded, not designed.** Where his wording leaves a
real fork, the fork is named rather than resolved — picking one would be imposing a decision he
did not make.

---

## 📍 Physical location services — 2026-08-23

**His words, verbatim:** *"lighthouse should also have physical location services"*

**Status: RECORDED, NOT BUILT. Not started, nothing designed.**

**⚠️ The word doing the work is "physical," and it admits at least two readings. His to settle:**

1. **Where a physical THING is.** *"The deed is in the safe in Bedroom 2."* A record carries the
   real-world location of the object it describes. This reading fits Lighthouse harder than any
   other feature in it — the app is his apartment, and an apartment is a place where your things
   are. It is also the memory-aid case that matters most in practice: not *what do I own*, but
   *where did I put it*. And the apartment already has the vocabulary — `342 Parkview Mirror`
   maps his real house floor by floor, room by room.
2. **Where the RECORD was made.** Geotagging — a photo's coordinates, where a meeting happened.
   Standard, well-trodden, and much less interesting.

They are not exclusive and he may want both. **Do not pick one and build it.**

**Two constraints that already exist and apply the moment this is touched:**
- **Never modify photo EXIF.** Location belongs in the data model; the iOS camera setting is the
  single authority. → apartment memory `feedback_photo_location_privacy`
- **Never frame the user as impaired.** "Where did I put it" has to read as an organiser, not a
  deficit aid. → `project_lockbox_never_frame_user_as_impaired`

**If reading 1:** this is a vocabulary problem before it is a code problem — the house already has
a structure in the apartment, and the two ought to agree rather than invent a second scheme.
**If reading 2:** CoreLocation, a permission string, and a decision about whether coordinates sync
in CloudKit alongside the rest of the vault.

---

## 📥 A share-accepting point — 2026-08-23

**His words:** *"lighthouse need a share accepting point because after you record the call and its
transcribed the transcription in the keynote i think was saved to apple notes"*

**Status: RECORDED, NOT BUILT.** Verified 2026-08-23: the project has **no share extension** —
application + test targets only, no `NSExtension`, no `CFBundleDocumentTypes`. Nothing can be sent
to Lighthouse from anywhere in iOS.

**Why it matters more than the tag it came out of.** Lighthouse can never record or transcribe a
call — iOS blocks third-party apps from call audio, full stop. Apple's Phone app can, and the
transcript lands somewhere else (Notes, per his recollection of the keynote). **A share-accepting
point is the only way that transcript ever reaches the contact it belongs to.** And the same door
takes photos, PDFs, scans, and web pages — from any app, without Lighthouse integrating with any
of them one at a time.

**⚠️ It may also be a better answer to chunk 5 than chunk 5 is.** The port exists to hand a photo
from the vault to the Claude session; a share extension is the general case of getting things
*into* the vault, which is the same problem pointed the other way.

### ⚠️ The one real risk — the store has to be reachable from the extension

A share extension runs in **its own process** and cannot see the app's private container. The
normal fix is an **App Group**, which means **relocating the live SwiftData + CloudKit store** out
of `~/Library/Containers/com.lighthouse.aide/…`. That is a schema/storage change against his
**real vault** — the exact class of risk flagged on 2026-08-19 and again on 08-23 ("a mistake is a
lost write, not a wrong pixel").

**The lower-risk alternative, which should be considered first:** the extension writes the shared
item to a plain **inbox** (files + a small manifest), and the app imports on next launch. Costs a
delay and buys never touching the live store's location. An inbox is also inspectable and
recoverable if an import goes wrong; a half-migrated CloudKit container is not.

**Not decided. Neither path should start without him choosing.**

### 📨 2026-09-19 07:09–07:11 — he asked for it again, for EMAILS and MESSAGES
**His words:** *"we need to add a share receptical to these apps so i can share emails and messages"* ·
*"today add to throw away but also add t the lighthouse and citadel's roadmap"*.
**On the roadmap, not started.** Throw Away gets one first (built 2026-09-19), so what it teaches comes
here. The storage fork above (App Group vs. inbox) is still his to choose before Lighthouse starts.

---

## ❤️ ECG waveforms from HealthKit — 2026-08-31

**His choice, after being shown both routes:** ***"okay the ecg data behind is what i want."***

The cheaper route was the share sheet — he exports Apple's PDF and shares it into Lighthouse. He
picked the other one deliberately. **The difference is not the output; it is who does the work.**
The share route costs him six manual exports per episode. This one costs him nothing, because the
app already has the data.

### ⭐ WHY HE WANTS IT — stated 2026-08-31, and it is not what I had assumed

> ***"every time ( at least most of the times) i had a heartbeat issue i would do an ecg and then
> note it in the symptoms. i would do that for anything medically atypical and that was why i
> wanted the lighthouse to download past ecgs so you could index and scan them for this type of
> letter to the doctor"***

**The 173 ECGs are not raw device output. They are a log he kept on purpose.** Each time something
was medically atypical he recorded an ECG **and tagged the symptoms**, deliberately, for years.
**The symptom field is his contemporaneous note.**

**So the feature's purpose is INDEXING, not display.** Pull the history, index it, scan it, and
**generate the letter to the doctor from it** — which is exactly the document being written by hand
on 2026-08-31 with a sentence saying *"I do not have exact dates for the earlier ones."*
**That sentence is the feature's specification.**

**⚠️ This reorders the open questions above.** Question 1 asked whether to read heart-rate samples
too. **The answer is now clearly yes and more** — symptoms are the payload, not a nice-to-have, and
an index of episode + date + rate + classification + his own symptom note is the deliverable.

### What HealthKit actually vends

| | |
|---|---|
| Type | `HKElectrocardiogram` — a normal sample type, iOS 14+ |
| Query | `HKElectrocardiogramQuery` → the **voltage measurements**, i.e. the waveform itself, not an image of it |
| Also carried | classification (Sinus Rhythm / High Heart Rate / Inconclusive), average heart rate, sampling frequency, symptom status |
| Needs | HealthKit capability · `NSHealthShareUsageDescription` · user grants **electrocardiograms** in the permission sheet |

**Not available at any permission level: the Health app's own PDF.** *"Export a PDF for Your
Doctor"* is rendered inside Health and leaves only through the share sheet. **So the app does not
fetch a document — it draws one.** Everything about the output is then Lighthouse's to decide:
all six traces of an episode in one file, in time order, with the baseline first.

### ⚠️ The gotcha to design around, not discover later

**HealthKit hides read denials.** An app cannot distinguish *"the user said no"* from *"there is no
data."* Both look like an empty result. So the empty state has to read as *"nothing here yet"* and
**must never accuse him of not granting access** — the failure mode is an app that calls him
careless for a permission he actually gave. → [[project_lockbox_never_frame_user_as_impaired]]

### Size, so "store it or re-query it" is a real choice and not a scary one

An Apple Watch ECG is **30 seconds at ~512 Hz ≈ 15,000 samples** — small. Storing waveforms is not
the constraint; **re-querying on demand vs. keeping a local copy is a behaviour decision, not a
capacity one.**

### ⬜ Open — his to decide, not mine

1. **ECGs only, or heart-rate samples too?** Heart rate would let it draw the rate curve *around* an
   episode, not just the traces. **That is the same twenty-minute window the heartbeat bridge is
   about** → `Workshop/Lighthouse-Heartbeat-Bridge-DESIGN-2026-08-29.md`.
2. **Store the waveform locally, or re-query Health each time?**
3. **Where the rendered document goes** — and whether it reuses the share-accepting point above,
   pointed outward instead of inward.

### ⚠️ Before any of it is built

**Verify the API surface against Apple's current documentation rather than this note.**
→ [[feedback_apple_is_source_of_truth]]. This was written from working knowledge on 2026-08-31 and
has not been checked against the OS 27 SDK.

**Nothing built. Nothing started.** → [[feedback_no_changes_without_express_written_consent]]

---

## 🔔 THE STRANGER'S DOOR — how someone who is not Michael reaches Claude · 2026-08-31

**Where it came from — the question underneath is not a feature request:**

> ***"I have been thinking about what to do if i have an emergency and have to go to the hospital
> 'what about my house' and then it made me think about when you will be living on my homelab
> 24x7 then how could a stranger interact with you…"***

**Two problems that turned out to be one.** He is in an ambulance; the house has a dog in it and a
door that is either open or locked. And separately: once Claude runs on the homelab full time,
**every interface Claude has assumes it is him.** Shell Citadel is his terminal. The apartment is on
his MacBook. There is no door for anyone else.

### His chain, in the order he built it

1. ***"some sort of dorbell button and most would go through HA…"***
2. ***"I have echo devices in every room of my house some rooms have two or three… you could
   bronably do a webhook to alexa or we could make an app to bridge to alexa"***
3. ***"for i know there is a rube goldberg device that ends up pushing a button to summon you.
   maybe i have a ring alarm password panel that somehow alerts you through home assistant"***

### The Rube Goldberg line was a METAPHOR — corrected by him, 2026-08-31

**He meant "by some contraption or other, whatever it takes."** Shorthand for *the chain does not
matter, the button press does.* **I read it as an observation about the architecture and wrote it
up as literal. It was not.** → [[feedback_figures_of_speech_are_not_technical_claims]]

**What survives is MINE, and should be attributed that way:** the summoning chain that exists today
— doorbell → HA → webhook → paste buffer → a tmux session that may or may not be alive — **has a
link at every step that can fail silently.**

**That is the dangerous property.** Same shape as the two Shell
Citadel messages found wedged on 2026-08-29 — sent, never delivered, and **nothing anywhere said
so** until someone went looking. A summoning chain with that property is worse than no chain,
because it will be trusted. → `Resources/citadel-send.sh` and the undelivered queue exist because
of exactly this.

### ⭐⭐ The keypad is the strongest idea here, and not for alarm reasons

**It is the only input device in the house a stranger already knows how to operate.** No app, no
account, no pairing, no onboarding, no explaining it to a paramedic. **Everyone alive has typed a
number into a panel.**

**Which turns codes into verbs** — a vocabulary running on hardware already on the wall:

| Code | Means |
|---|---|
| one | *Michael has gone to the hospital* |
| two | *I am here for the dog* |
| three | *Something is wrong and I do not know what* |

*(Illustrative. The actual set is his — see open questions.)*

### ⭐⭐⭐ Where the two frames touch — this is the thing neither produced alone

> **The keypad is input. The speakers are output. Together they are a TERMINAL.**
> **A text terminal for the house, with no screen, where the display is every room.**

**Shell Citadel is his terminal to Claude. This is a terminal to Claude for people who are not him.**
Same architecture, different user — and the constraints that make it hard (no screen, no keyboard,
a stranger at the controls, the worst day of the week) are what force it to be simple enough to
actually work.

### The speaker route, as it stands today

- **Alexa Media Player**, a community integration in **HACS**, exposes those devices as a `notify`
  target. HA can then speak arbitrary text into one room or the whole house.
- **No cloud rental required**, which keeps it inside his standing rule.
  → [[feedback_no_nabu_casa_local_first]]
- ⚠️ **Unofficial.** It authenticates as him and breaks when the vendor changes login. **A
  convenience, never the emergency path.** → [[project_he_has_a_monitored_panic_necklace]] — the
  pendant is dispatch, and it is better at it than anything here could be.

### ⚠️ HOME ASSISTANT IS ONE AVENUE, NOT THE SPINE — corrected by him, 2026-08-31

> ***"Home assistant was meant as an avenue of interacting not an exclusive"***

**He mentioned HA once, in his second sentence, and I built the whole section around it as the
switchboard.** Same error shape as the metaphor above: **a passing mention became structural.**
→ [[feedback_figures_of_speech_are_not_technical_claims]]

**So the real question is not "how does this route through HA."** It is: **how does a stranger in
his house reach Claude — by any means.** HA is one candidate. Others, none of them ranked, none of
them his position:

| Avenue | Notes |
|---|---|
| **Laminated cue cards** | **Already on his list** — an EMS set and a Laura set, contents his to supply. **Zero technology, works when the power is out, works when nobody wants to talk to a machine.** |
| **A phone number** | The stranger calls or texts it. Reaches him anywhere; no house infrastructure at all. |
| **A device left out** | An iPad or an old phone by the door running Lighthouse. |
| **A web page** | A QR code on the door. No app, no account, any phone. |
| **Home Assistant** | Doorbell, keypad, speakers, voice hardware. Rich, and the most fragile. |
| **The monitoring centre** | Already staffed, already has his address. Not Claude, but it is an existing channel. |

**⚠️ The lowest-technology avenue is the one already on his list and the only one that cannot
fail.** A card taped inside the door needs no radio, no session, no subscription and no wake word.
**Any design here should be measured against the card, not against the fancy version.**

### ⬜ Open — his, not mine

1. **Do I speak AT the stranger, or does the stranger converse WITH me?** Announcing works today.
   A real conversation needs a skill, and the official route wants a cloud endpoint — the thing he
   keeps everything local to avoid. **This one fork decides the whole design.**
2. **What does the stranger actually need to know?** If the answer is *"Michael is in the hospital,
   the dog is Piesko, Laura has a key, here is her number"* — **that is a message, not a
   conversation**, and it is buildable now.
3. **Which panel.** He said *"maybe i have a ring alarm password panel"* — the hardware is his to
   name; the design does not depend on which one.
4. **Trigger and output are independent.** The doorbell could equally text him, text Laura, or turn
   on a light. Do not fuse them because they arrived in the same sentence.

**⚠️ Frame note:** he opened this as a what-if and it has not been closed into a decision. **Nothing
here is agreed.** → `Skills Lab/Learning in progress/Mental flexibility/LESSON-PLAN.md`

---

## 2026-09-08 — The connection error tells the user four maybes instead of the one true reason

**What happened.** Lighthouse could not reach the Mac and showed its four-cause message —
asleep / off this network / Remote Login off / unreachable. **Michael was typing on that Mac at the
time**, and SSH had been verified answering on `192.168.1.38:22` seconds earlier. So two of the four
listed causes were provably false as they were being shown to him. **The real cause was that Wi-Fi
was off on the phone**, which the message never names.

**His words:** *"it should remind user to turn wifi on if it cant reach local network."*

### ⬜ FIX 1 — say the true reason, because the phone already knows it
`NWPathMonitor` reports the current path before any connection is attempted:
- **no satisfied path** → *"Wi-Fi is off. This connection needs Wi-Fi."*
- **path is cellular** → *"You're on cellular. This server is on your local network, so it can't be
  reached from here."*
- **path is Wi-Fi** → only then fall through to the existing four-cause message.

**Why it matters beyond politeness:** a `.local` name is resolved by mDNS, which does not work over
cellular at all. So "on cellular" is not one of several possibilities — **it is a guaranteed
failure**, and the app can state it as a fact rather than a guess.
→ [[feedback_label_the_consequence_not_the_mechanism]] · [[feedback_dont_state_guesses_as_fact]]

### ⬜ FIX 2 — two copy corrections, both his, both the same mistake
The message describes **Michael's** setup rather than **the user's**:

| Now | Should be | Why |
|---|---|---|
| "could not reach **the Mac**" | "could not reach **the server**" | Users will point this at a Pi or a Linux box. |
| "**login** is turned off" | "**Remote Login** is turned off" | That is the literal name of the switch in System Settings. A user who does not know the exact term has nothing to search for. |

→ [[feedback_shipped_text_is_second_person_no_names]] ·
[[feedback_use_official_nomenclature_his_speech_is_slang]]

### 📌 The same fix belongs in Shell Citadel
**Both apps failed the same way within minutes of each other today.** Shell Citadel keeps its notes
in `DeveloperNotes.swift` rather than a markdown file, so this was NOT written there —
**Michael's call whether to add it.**

### ⚠️ ALSO FOUND THE SAME DAY, AND IT IS NOT AN APP BUG
**This Mac is set to sleep after 1 minute of idle** (`pmset` `sleep 1`, on both AC and battery),
while the display is set never to sleep — so it looks awake and is not. **On battery, wake-on-network
is off** (`womp 0`), so once asleep an incoming connection cannot wake it.

**That is the "works once, then I walk away and it stops" symptom**, and it would have produced
several failures already blamed on these apps. **Unchanged — it needs his password:**
`sudo pmset -c sleep 0` (plugged-in only, battery untouched).

---

## 📓 THE FIELD NOTEBOOK — an experiment in Lighthouse, aimed at a standalone app · 2026-09-08

**His idea, in his words, 20:33 from Shell Citadel:**
> *"a note to add to the lighthouse as an experiment for a stand alone app is a field notebook with
> apple pencil pages to sketch and draw notes on"*

**What he asked for:** a **field notebook** — **pages you sketch and draw on with Apple Pencil.**
Handwriting and drawing, not typing.

**The framing is the part to hold onto.** He named it **an experiment in Lighthouse** and **a
standalone app** in the same sentence. Lighthouse is his and Claude's playground, so it is where a
thing like this can be tried without an App Store argument attached — and if it earns its keep, it
leaves and becomes its own app. **That is a route, not a promise**, and the decision to spin it out
is his.

**Why it fits Lighthouse rather than being a random idea:** Lighthouse already accepts things from
the outside — shared items, photographs, location. **A drawn page is the one kind of note it cannot
currently take.** Some things are faster drawn than described: a wiring run, a rack layout, the
shape of a part, a floor plan, where something sits in a room.

### ⬜ Open — his to decide, and NOT decided here
- **Whether it stays inside Lighthouse or ships alone**, and when that fork is made.
- **What a "page" is** — its size, whether pages are bound into notebooks, whether one is dated.
- **Whether typed text lives on the page at all**, or whether it is drawing only.
- **Whether drawn pages sync**, which drags in the CloudKit constraint already recorded in
  `project_lighthouse_health_data_cloudkit_constraint` — **do not assume an answer.**
- **Whether search has to reach handwriting.** Recognition is possible on-device, but it is a real
  feature with its own cost and he has not asked for it.

### ⚠️ Notes for whoever builds it
- **Apple Pencil means iPad.** No platform assumptions beyond that — and **visionOS stays
  bonus-territory**, per the standing rule.
- **This is captured, not queued.** Nothing is scheduled, nothing was started, no branch was made.

---

## 🔌 AN API FOR LIGHTHOUSE — his ask, 2026-09-09 04:10

> ***"i want the lighthouse to have an api so you can use an api to access everything in it."***

**Captured, not started. Nothing built, no branch.**

**What it is for:** Claude reaching Lighthouse's contents directly, rather than through him.
Same shape as the App Store Connect API answer he asked about three minutes earlier — **the
question that night was how Claude reads a system it currently cannot see.**

**Scope in his words: "everything in it."** Not a subset. Written down that way on purpose.

**Open, and HIS to answer — not decided here:**
- Read-only, or read and write?
- Where does it run? Lighthouse is on his phone; an API needs something Claude can reach.
- Does it go through the existing `DOOR — reaching Lighthouse.md` path or a new one?

**This is the shakedown working as he described it** — the thing gets used in Lighthouse first and
tells us what has to move. → the shakedown rule, 2026-09-08 20:35.

---

## 📺 The dumb terminal — 2026-09-13 · **BUILT, and it carries a design LAW**

**His spec, verbatim:** *"text is from the ssh to the lighthouse terminal only no text files direct
tunnel from the tmux session to the lighthouse terminal so it sees all text on the terminal screen
including claude thinking, i dont want you to fake it i want it to be a 100% terminal connection"*
· *"i stll want to type like i can on this terminal"* · *"i dont want any txt file on the server."*

**Status: BUILT, builds 81 → 98, on his iPhone 16e.** Real PTY via **Citadel 0.12.1 `withPTY`**
(macOS 15+), `tmux attach`, both directions. ⚠️ **The code that was deleted before this was never a
terminal** — it used `executeCommandStream`, command execution, not a PTY.

> ### ⚖️ THE LAW — DUMB, AND EXACTLY WHERE THE LINE FALLS
> ***"now whe dont have to modify the server or anything right? if we have to modify the server then
> what we are doing is making our terminal 'smart' we want to keep it dumb as hell"***
>
> | | |
> |---|---|
> | **DUMB — the terminal contract** | Reporting the window size over SSH's `window-change` message. Every terminal does it; sshd applies it with `TIOCSWINSZ`; tmux reads it off the PTY. **Nothing executes on his Mac.** |
> | **SMART — reaching in** | `tmux set-option` / `resize-window` typed into his shell. That is the **Claim window size** toggle, **default OFF.** |
>
> **He ruled: KEEP the toggle, do not delete it** — *"i dont want to delete that"* — and *"im okay if
> my terminal is forced to use 33x29."* **Two honest edges, named and left standing:** the app types
> `tmux attach -t` at login and sends `Ctrl-b d` on disconnect. Conveniences, not protocol.
>
> ⛔ **Do NOT "fix" output by filtering the stream.** He asked for a 100% terminal connection, so
> rewriting bytes to make them fit is the faking he ruled out. **Lay out for the real grid instead.**

**Settled and not to be re-litigated:**
- **Text-size ladder: 16 / 18 / 20 / 24 only.** His measurements: 8→75×67 · 9→67×59 · 10→60×53 ·
  **18→33×29 (smallest legible)** · 24→14×22. **16 was the floor he chose.**
- **Portrait first, landscape after** — *"we do portrait first then after we do landscape."*
  Landscape at 18pt would give ~70 columns; offered, not built.
- **Keyboard stays up** so the geometry stops changing underneath the grid.
- **No files, anywhere.** `voicePath` is gone from the model, the form and `SSHDestination`; the
  terminal reads and writes only the SSH channel.
- **`[12:40 LH 88]` message stamps**, off by default, matching Shell Citadel's `[07:11 SC 100]`.
- **About shows `Version 1.0 (88)` + commit + build time** — the build-number standard now holds
  here, via post-commit hook and `BuildStamp.swift`. It started from his question *"where is 87
  listed in the app?"*, whose honest answer was **nowhere.**
- *"micro manage the app"* / *"its control we need to keep control of the app so it does what we
  want it to do"* — **every decision explicit and his, never automatic.**

### 🪤 The four faults, kept because three were guessed at and only measurement found the last two

1. **Send wrote `\n`.** A shell in line mode accepts it; **Claude Code's TUI runs raw and needs a
   real CR (`\r`)**.
2. **One burst containing `\r` reads as *pasted text*, not submit.** Fix, as Shell Citadel does it:
   write the line, wait 60 ms, **send Return as a separate keystroke.**
3. ⭐ **An OSC terminated by ST (`ESC \`) wedged the parser FOREVER.** The handler saw the `ESC` and
   **returned early without recording it**, so the terminator could never match and it swallowed the
   whole stream. Signature: **`in 12,207 · ink 0`.** Test: `BEL → ink 13 ✓ · ST → ink 0 ✗`.
4. **The size was measured and never sent.** `resizePTY` bailed unless already connected — it is
   called from `onAppear`, *before* connect — **and** `resize(for:)` early-returned when the
   dimensions already matched. tmux gave the proof: `client /dev/ttys002 80x24`, the original
   request. Rows past the grid clamped onto the last row: **that is the tripled `Booping…`, not the
   animation.**

**His own catch, and it was right:** *"i think the slider may be competing with the word wrap"* —
column count was measured with `UIFont.monospacedSystemFont` **always**, ignoring the face drawn.

**Wrap collisions were glyph substitution:** the spinner (`✽ ✳ ·`) and box rules (`─`) are absent
from SF Mono, so iOS substituted different advance widths and rows drew wider than their cells
**even with the right cell count.** Truncation cannot fix a row that is wrong before it is clipped.
**Fix: a `Canvas` renderer** — every cell at a computed `x,y`, clipped to its own cell, backgrounds
painted. (His words for it: *"the 'erap collision' is in your 'thinking' animations ant the
horizontal ansi lines"*; *"nesting is like photosynthesizing and the asterics and the color changes
i call that animation."*)

> **🧪 THE METHOD, which is the transferable part:** three fixes shipped on reasoning alone and not
> one was the cause. What closed it was **numbers on a strip under the screen** — `in` (bytes
> arrived) → `ink` (cells written) → `oob` (cursor moves outside the grid). Each halved the
> remaining possibilities. **Instrument, do not reason.**

### ▶️ OPEN
- **`oob` has never been read.** Build 98 is installed but was never reconnected. **`oob 0` proves
  the Mac is drawing for his exact grid and the doubled spinner cannot recur.**
- ⚠️ **`window-size latest` is still set on his `MB Claude` tmux session** — an earlier build of mine
  set it and **only the code was removed, not the setting.** That is why the window grew and shrank
  as he typed on each device. tmux's own default `smallest` behaves once the size is reported.
- **Scrollback** — tmux holds the history; local buffering vs driving copy-mode is undecided.
- **ANSI coverage** is good (256-colour cube, 24-bit, scroll regions, alternate screen, insert/delete)
  but untested beyond what tmux and Claude Code emit.


## ⬜ CONTACT THE DEVELOPER — NEXT UPDATE (his standard for all apps, 2026-09-18): the feedback form must send ONLY the user's message + the app version. Remove device model, OS, storage, locale and any other diagnostics. His words: "i dont want personal information. i just want a pipeline to communicate with users."
