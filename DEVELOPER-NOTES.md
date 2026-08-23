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
