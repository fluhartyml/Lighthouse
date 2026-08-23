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
