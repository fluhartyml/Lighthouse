# Health integration — the map

**Started 2026-09-01 at his ask: *"in the lighthouse, lets map out the health data integration."***
**Nothing is built. This is the decision surface, not a plan of record.**

---

## 1. The two directions — they are separate features

| | Direction | What it buys | Effort |
|---|---|---|---|
| **A** | **Health → Lighthouse** (read) | Heart rate, resting HR, HRV, ECG on his own timeline. The 8/29 episode stops being numbers read off a watch and retyped. | Medium |
| **B** | **Lighthouse → Health** (write) | The intake log's caffeine lands in `dietaryCaffeine`. His cup-equivalent standard is already the right shape. | Small |

**They can ship independently. B is smaller and provable in a day; A is the one with the payoff.**

---

## 2. ⭐ THE ARCHITECTURAL RULE — read live, never copy into the vault

**Query HealthKit when a view needs it. Let the result go. Persist nothing.**

Three reasons, in order of weight:
1. **Always current** — no reconciliation between a stale copy and the truth.
2. **No second owner** — Health already stores this properly; a duplicate in the vault is a
   liability with no benefit.
3. **It keeps Health data out of the CloudKit sync path entirely**, which sidesteps HealthKit's
   own framework rule about iCloud storage without needing an exception or a field-level scheme.

**⚠️ The one thing that would break it:** wanting Health data visible when Health is unavailable, or
wanting a *snapshot* attached to a specific event ("what my heart did during THIS recording").
**That is a real want and it is his call** — it is the only thing that argues for persisting, and it
changes the storage answer completely. **Decide this before writing code.**

---

## 3. Data types worth reading (direction A)

| Type | Identifier | Why |
|---|---|---|
| Heart rate | `heartRate` | The 8/29 case directly |
| Resting heart rate | `restingHeartRate` | Baseline — makes an episode legible as abnormal |
| HRV | `heartRateVariabilitySDNN` | Context a cardiologist actually reads |
| High/low HR events | `.highHeartRateEvent` / `.lowHeartRateEvent` | Watch already generates these |
| ECG | `electrocardiogramType` | **Six exist from 8/29.** Read-only, separate auth |

**Start with heart rate + resting HR.** The rest is additive once the plumbing works.

---

## 4. Write side (direction B)

- **`dietaryCaffeine`** — mg, which is HealthKit's unit. **His cup-equivalents convert on the way in.**
  ⚠️ He believes the Health *UI* takes cups and converts; **unverified, and it does not matter** —
  the log already carries both units.
- Source: `Sickbay/Intake Log/LOG.md` is the apartment's record; the app would need its own entry
  path. **Open question: does Lighthouse become the place he logs intake, or does it only read?**

---

## 5. Dependencies and gates

1. **HealthKit capability on the App ID** — Lighthouse has been waiting on the App ID + CloudKit
   container being created in the portal. **Buildable and compilable without it; not runnable on
   device.**
2. **Apple Developer Program membership expires 2026-09-10 GMT.** Gates the portal work above.
3. **Usage strings** — `NSHealthShareUsageDescription`, `NSHealthUpdateUsageDescription`.
4. **Authorization is per-type and read/write are separate.** HealthKit never reveals whether READ
   was denied — a denied read looks identical to no data. **Design for "no data" as a normal state,
   not an error.**

---

## 6. The forks that are HIS, not mine

1. **Which direction first** — read, write, or both.
2. **Live-read only, or snapshot-on-event?** (§2) — the storage answer depends on it.
3. **Does Lighthouse become the intake-logging surface**, or stay read-only against Health?
4. **Where it surfaces** — a timeline view, attached to a contact, or its own room.

---

# 7. ⭐ HIS DESIGN, 2026-09-01 — A SHELL, NOT A VAULT

> ***"a new section that resembles a vault but is structurally different because it is a vault that
> shells around, encases the health app data."***

**This is the architecture, and it is better framed than §2 was.** The vault is the **presentation**;
**HealthKit remains the owner of the data.** Nothing is copied in. The section *looks* and
*navigates* like the vault he already knows, and underneath it is a live window.

## Why "structurally different" is literally true

**The existing seven folders are `Folder` records in SwiftData**, seeded by `DefaultFolderSeeder`,
each carrying a `FolderTemplate`, **and they sync through CloudKit.**

| | The seven vault folders | The health shell |
|---|---|---|
| Backing store | **SwiftData `Folder` + `VaultItem`** | **HealthKit queries. No model objects.** |
| Persistence | Yes | **None** |
| CloudKit | **Syncs** | **Never touches it** |
| Created by | `DefaultFolderSeeder` | **Not seeded — it is not a folder** |
| Counts | `items.count` | **Result of a query, live** |
| Empty state | "no items yet" | **"no data" OR "not authorised" — indistinguishable, by design of HealthKit** |

**⛔ DO NOT implement it as an eighth `FolderTemplate` case.** That is the one shortcut that would
look right in the sidebar and quietly put health data into the CloudKit container. **The visual
similarity he is asking for must be achieved in the VIEW layer only.**

## Sidebar shape

```
LIGHTHOUSE                        ← existing, SwiftData + CloudKit
  Add folder
  Cards 0 · Codes/Accounts 0 · Notes–Journal 0 · Contacts 0 · Receipts 0

HEALTH  (his new section)         ← live shell over HealthKit, persists nothing
  Heart Rate · Resting HR · HRV · ECG · Caffeine
```

**A visual separator between the two sections is load-bearing, not decoration** — it is the only
thing on screen that tells him which records are his and which are Health's.

## What this settles and what it does not

- ✅ **Settles §2** — live read, no snapshotting, no field-level encryption scheme needed.
- ✅ **Settles the storage question** — there is no storage.
- ❓ **Still open:** whether an event ("what my heart did during THIS recording") ever needs a frozen
  snapshot. **A snapshot is the one thing that would break the shell** and put health data into the
  vault for real. **His call, and it should be a deliberate exception if it happens at all.**
