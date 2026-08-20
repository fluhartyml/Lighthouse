//
//  CRMSupport.swift
//  Lighthouse
//
//  Contacts CRM data (roadmap 010a/b/c), stored as JSON collections on the
//  contact's VaultItem (the additive pattern, no new @Model / relationship):
//   • 010a Interaction — a running log of calls/texts/emails/meetings.
//   • 010b SignificantDate — birthdays/anniversaries/etc, pushable to Calendar.
//   • 010c Follow-up — an opt-in "reach out every N days" overdue nudge.
//

import Foundation

/// One logged interaction with a contact (roadmap 010a).
struct Interaction: Codable, Identifiable, Hashable {
    var id = UUID()
    var date = Date()
    var type: String = "call"   // call · text · email · met · other
    /// The jotting typed onto this interaction.
    ///
    /// KEPT, but no longer the truth. Since 2026-08-20 a note is a real record
    /// living once in the master, and `noteID` points at it. This string stays as
    /// the pre-migration value and as the CloudKit-safe fallback for an entry that
    /// has not been read since — never edited once `noteID` is set, so the two can
    /// not drift. Michael locked that an interaction's note "should become a note
    /// record" on 2026-08-19.
    var note: String = ""
    /// The real note this interaction points at, once migrated. Optional and
    /// defaulted, so every entry written before today keeps decoding.
    var noteID: UUID? = nil
    // Frozen snapshot of the quick tag's label + icon, captured when the tag is
    // later edited or deleted, so a logged interaction keeps how it looked at
    // the time — editing/deleting a tag must NOT rewrite past log entries
    // (Michael, 2026-07-10: "auto-update is fine, just not for the history").
    // Nil until frozen; while nil the display falls back to a live tag lookup.
    var label: String? = nil
    var iconName: String? = nil

    static let types = ["call", "text", "email", "met", "other"]
}

/// What KIND of dated item this is (Michael, 2026-08-19). One list holds them all;
/// the kind is what decides where it belongs and, later, which Apple app it syncs
/// to. Raw values are stored, so adding a case never breaks existing entries.
///   • appointment — a booked, one-off event that occupies time  → Calendar
///   • due         — a recurring obligation, e.g. a yearly vaccine → Reminders
///   • birthday / anniversary — the original "significant date" uses → Calendar
enum DateKind: String, CaseIterable, Identifiable {
    case appointment, due, birthday, anniversary, other

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .appointment: return "Appointment"
        case .due:         return "Due"
        case .birthday:    return "Birthday"
        case .anniversary: return "Anniversary"
        case .other:       return "Other"
        }
    }

    var iconName: String {
        switch self {
        case .appointment: return "calendar.badge.clock"
        case .due:         return "checklist"
        case .birthday:    return "birthday.cake.fill"
        case .anniversary: return "heart.fill"
        case .other:       return "calendar"
        }
    }

    /// Whether this kind belongs in Apple Reminders (a task to do) rather than
    /// Apple Calendar (a block of time). Used by the sync work, not by the UI yet.
    var isTask: Bool { self == .due }
}

/// How a dated entry ended (Michael, 2026-08-19).
///
/// He removed the need for the app to ASK. Writing a summary infers you were
/// there — the act of capturing IS the signal — and you can also mark attended
/// with nothing written, which he named exactly right: "this page intentionally
/// left blank." Deliberately empty, not accidentally empty.
///
/// The third state matters as much as the other two. No summary means UNKNOWN,
/// never "cancelled": he may have gone and simply written nothing, and asserting
/// he skipped it would be putting wrong information into a memory aid.
enum Attendance: String, Codable, CaseIterable, Identifiable {
    case unknown, attended, cancelled

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .unknown:   return "Not recorded"
        case .attended:  return "Attended"
        case .cancelled: return "Cancelled"
        }
    }
    var iconName: String {
        switch self {
        case .unknown:   return "questionmark.circle"
        case .attended:  return "checkmark.circle.fill"
        case .cancelled: return "xmark.circle"
        }
    }
}

/// A significant date for a contact (roadmap 010b).
struct SignificantDate: Codable, Identifiable, Hashable {
    var id = UUID()
    /// The kind of dated item (2026-08-19). Stored as a raw string and defaulted,
    /// so every pre-existing entry keeps loading and simply reads as "other".
    var kindRaw: String = DateKind.other.rawValue
    var label: String = ""      // Birthday · Anniversary · Met on · custom
    var date = Date()           // carries time as well as day (Michael, 2026-07-11)
    var recurring: Bool = true  // birthdays/anniversaries repeat yearly
    var note: String = ""       // optional description (added 2026-07-11)
    /// The real note this dated entry points at, once migrated (2026-08-20). Same
    /// contract as Interaction.noteID: the string above is the pre-migration value
    /// and is never edited once this is set.
    var noteID: UUID? = nil
    // Local-notification lead time, in MINUTES BEFORE the date/time. nil = no
    // reminder; 0 = notify at the moment it arrives. Scheduled via NotificationService
    // (added 2026-07-11 — Michael wanted per-date lead time).
    var reminderLeadMinutes: Int? = nil

    // MARK: Meeting summary (Michael, 2026-08-19)
    //
    // He named the object: a MEETING SUMMARY — one per appointment, holding what
    // happened plus whatever came with it: notes, scans, photos, and (once the
    // Transcript Keeper work lands) the recording and its transcript.
    //
    // The capture surface opens at the START of the meeting and stays open. HE is
    // the end signal, so the app never has to guess a duration or fire a prompt
    // mid-sentence while a doctor is still talking. And an open meeting is NOT a
    // running microphone — recording stays a separate thing you start and stop —
    // so leaving one open overnight costs nothing.

    /// Free text written during or after the meeting. Non-empty implies attended.
    var summary: String = ""
    /// Photos and scans captured against this meeting: references into the master
    /// photo library, never copies.
    var summaryAssetIDsJSON: String = ""
    /// How it ended. Raw so a future case never breaks existing entries.
    var attendanceRaw: String = Attendance.unknown.rawValue

    /// Typed view of `kindRaw`; unknown/missing values read as `.other`.
    var kind: DateKind {
        get { DateKind(rawValue: kindRaw) ?? .other }
        set { kindRaw = newValue.rawValue }
    }

    /// Typed view of `attendanceRaw`; unknown/missing reads as `.unknown`.
    var attendance: Attendance {
        get { Attendance(rawValue: attendanceRaw) ?? .unknown }
        set { attendanceRaw = newValue.rawValue }
    }

    /// The meeting's captured photos, as ordered references into the master.
    var summaryAssetIDs: [UUID] {
        get {
            guard let data = summaryAssetIDsJSON.data(using: .utf8),
                  let arr = try? JSONDecoder().decode([String].self, from: data)
            else { return [] }
            return arr.compactMap { UUID(uuidString: $0) }
        }
        set {
            summaryAssetIDsJSON = (try? JSONEncoder().encode(newValue.map(\.uuidString)))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
    }

    /// True once anything has been captured — the signal that he was there.
    var hasSummary: Bool {
        !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !summaryAssetIDs.isEmpty
    }

    /// What the record actually says about attendance. Writing a summary infers
    /// attendance, so he never answers a question the app can work out itself.
    var effectiveAttendance: Attendance {
        attendance == .unknown && hasSummary ? .attended : attendance
    }

    init() {}

    // Custom decode so dates saved before `note`/`reminderLeadMinutes` existed still
    // load: synthesized Codable throws `keyNotFound` on a missing key even when the
    // property has a default, which would drop every pre-existing entry.
    enum CodingKeys: String, CodingKey { case id, kindRaw, label, date, recurring, note, reminderLeadMinutes, summary, summaryAssetIDsJSON, attendanceRaw }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id        = try c.decodeIfPresent(UUID.self,   forKey: .id) ?? UUID()
        kindRaw   = try c.decodeIfPresent(String.self, forKey: .kindRaw) ?? DateKind.other.rawValue
        label     = try c.decodeIfPresent(String.self, forKey: .label) ?? ""
        date      = try c.decodeIfPresent(Date.self,   forKey: .date) ?? Date()
        recurring = try c.decodeIfPresent(Bool.self,   forKey: .recurring) ?? true
        note      = try c.decodeIfPresent(String.self, forKey: .note) ?? ""
        reminderLeadMinutes = try c.decodeIfPresent(Int.self, forKey: .reminderLeadMinutes)
        summary             = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        summaryAssetIDsJSON = try c.decodeIfPresent(String.self, forKey: .summaryAssetIDsJSON) ?? ""
        attendanceRaw       = try c.decodeIfPresent(String.self, forKey: .attendanceRaw) ?? Attendance.unknown.rawValue
    }

    /// The selectable lead-time presets: (display label, minutes-before). `nil`
    /// minutes = "Off". Shared by the picker and the row's reminder badge.
    static let leadOptions: [(label: String, minutes: Int?)] = [
        ("Off", nil),
        ("At time", 0),
        ("15 minutes before", 15),
        ("30 minutes before", 30),
        ("1 hour before", 60),
        ("1 day before", 1_440),
        ("1 week before", 10_080),
    ]

    /// Short human label for the row badge, e.g. "1 day before"; nil when off.
    var reminderDescription: String? {
        guard let lead = reminderLeadMinutes else { return nil }
        switch lead {
        case 0:       return "At time"
        case 60:      return "1 hour before"
        case 1_440:   return "1 day before"
        case 10_080:  return "1 week before"
        default:
            if lead % 1_440 == 0 { return "\(lead / 1_440) days before" }
            if lead % 60 == 0    { return "\(lead / 60) hours before" }
            return "\(lead) minutes before"
        }
    }
}

extension VaultItem {
    // MARK: 010a — interaction log (newest first)

    var interactions: [Interaction] {
        get {
            guard let data = interactionsJSON.data(using: .utf8),
                  let list = try? JSONDecoder().decode([Interaction].self, from: data)
            else { return [] }
            return list.sorted { $0.date > $1.date }
        }
        set {
            interactionsJSON = (try? JSONEncoder().encode(newValue))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
    }

    func addInteraction(_ interaction: Interaction) {
        var list = interactions
        list.append(interaction)
        interactions = list
    }

    /// Replace an existing interaction (matched by id) with an edited copy —
    /// used when a logged entry is long-pressed to add a note or adjust its
    /// date/time. No-op if the id is no longer present.
    func updateInteraction(_ interaction: Interaction) {
        var list = interactions
        guard let idx = list.firstIndex(where: { $0.id == interaction.id }) else { return }
        list[idx] = interaction
        interactions = list
    }

    // MARK: 010b — significant dates

    var significantDates: [SignificantDate] {
        get {
            guard let data = significantDatesJSON.data(using: .utf8),
                  let list = try? JSONDecoder().decode([SignificantDate].self, from: data)
            else { return [] }
            return list
        }
        set {
            significantDatesJSON = (try? JSONEncoder().encode(newValue))
                .flatMap { String(data: $0, encoding: .utf8) } ?? ""
        }
    }

    // MARK: 010c — follow-up nudge

    /// The most recent interaction date, or nil if there are none.
    var lastInteractionDate: Date? { interactions.first?.date }

    /// True when follow-up is enabled and the last contact is older than the
    /// chosen interval (or there's been no contact yet).
    var isFollowUpOverdue: Bool {
        guard followUpEnabled else { return false }
        guard let last = lastInteractionDate else { return true }
        let due = Calendar.current.date(byAdding: .day, value: followUpIntervalDays, to: last) ?? last
        return Date() >= due
    }
}
