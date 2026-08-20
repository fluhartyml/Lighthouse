//
//  ContactCRMView.swift
//  Lighthouse
//
//  The CRM block on a contact's detail (roadmap 010a/b/c): a follow-up nudge, an
//  interaction log, and a Dates & Reminders list that pushes to Apple Calendar.
//  A dated entry carries a KIND (appointment / due / birthday / …) so a booked
//  visit and a recurring obligation can sit on the same contact and be told
//  apart — Michael's vet needs both at once (2026-08-19). Data lives
//  on the contact's VaultItem (see CRMSupport). The app never nags on its own —
//  follow-up is opt-in per contact and only surfaces an in-app "overdue" note.
//

import SwiftUI
import SwiftData
import EventKit

struct ContactCRMView: View {
    /// The logged interaction waiting on a delete confirmation. Michael locked
    /// (2026-08-19) that deleting an interaction deletes the note written on it —
    /// "if you delete the interaction the note is deleted after a confimation" —
    /// so the confirmation is the feature, not politeness.
    @State private var pendingDelete: Interaction?

    @Bindable var item: VaultItem

    @Query private var vaultMeta: [VaultMetadata]
    @Environment(\.modelContext) private var modelContext
    @State private var interactionSheet: InteractionSheetMode?
    @State private var dateSheet: SignificantDateSheetMode?
    @State private var dateStatus: String?
    @State private var followUpStatus: String?
    /// Calendars this device can write to, loaded once when the block appears.
    @State private var availableCalendars: [EKCalendar] = []
    /// The dated entry whose meeting summary is open.
    @State private var summaryFor: SignificantDate?

    /// The app-wide quick-interaction tags (editable in Settings), read from the
    /// CloudKit-synced marker so they persist across reinstall and devices.
    private var quickTags: [QuickTag] { QuickTagStore.load(VaultMetadata.quickTagsJSON(from: vaultMeta)) }

    var body: some View {
        crmContent
            .confirmationDialog("Delete this logged interaction?",
                                isPresented: Binding(get: { pendingDelete != nil },
                                                     set: { if !$0 { pendingDelete = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) { confirmDelete() }
                Button("Cancel", role: .cancel) { pendingDelete = nil }
            } message: {
                Text(pendingDelete?.noteID == nil
                     ? "This removes the entry from the log."
                     : "The note you wrote on it is deleted with it, unless something else points at that note.")
            }
    }

    private func confirmDelete() {
        guard let entry = pendingDelete else { return }
        // Drop the note the same way any other holder does, so reference counting
        // still decides whether the note itself dies — a note shared with another
        // record survives this.
        if let noteID = entry.noteID {
            item.interactions = item.interactions.map {
                var i = $0; if i.id == entry.id { i.noteID = nil }; return i
            }
            if MasterNoteLibrary.referenceCount(of: noteID, in: modelContext) == 0,
               let note = MasterNoteLibrary.notes(for: [noteID], in: modelContext).first {
                modelContext.delete(note)
            }
        }
        item.interactions.removeAll { $0.id == entry.id }
        pendingDelete = nil
    }

    private var crmContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            followUpBlock
            interactionBlock
            datesBlock
        }
        .sheet(item: $summaryFor) { entry in
            MeetingSummaryView(contactName: item.filingName, value: entry) { updated in
                var list = item.significantDates
                if let idx = list.firstIndex(where: { $0.id == updated.id }) {
                    list[idx] = updated
                    item.significantDates = list
                }
            }
        }
        .task {
            if availableCalendars.isEmpty {
                availableCalendars = await EventKitService.writableCalendars()
            }
        }
    }

    // MARK: - 010c Follow-up

    private var followUpBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Follow-up")
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(.secondary)
            Toggle("Remind me to reach out", isOn: $item.followUpEnabled)
                .font(.system(size: 18))
                // Turning it on now creates a real reminder. Michael found the
                // bug the honest way: "i dont recall anything notifying me."
                // He was right -- this drew a bell inside the app and scheduled
                // nothing at all, so you only learned you were overdue if you
                // opened Lighthouse and went looking. A reminder you have to go
                // looking for is not a reminder, and the person this app is for
                // is exactly the person who will not go looking.
                .onChange(of: item.followUpEnabled) { _, on in
                    if on { Task { await scheduleFollowUpReminder() } }
                }
            if item.followUpEnabled {
                Stepper("Every \(item.followUpIntervalDays) days",
                        value: $item.followUpIntervalDays, in: 1...365)
                    .font(.system(size: 18))
                    .onChange(of: item.followUpIntervalDays) { _, _ in
                        Task { await scheduleFollowUpReminder() }
                    }
                if item.isFollowUpOverdue {
                    Label(overdueText, systemImage: "bell.badge")
                        .font(.system(size: 18, weight: .semibold))
                        .foregroundStyle(.orange)
                }
                if let followUpStatus {
                    Text(followUpStatus)
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }
                Button {
                    Task { await scheduleFollowUpReminder() }
                } label: {
                    Label("Send to Reminders now", systemImage: "checklist")
                        .font(.system(size: 18))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
            }
        }
    }

    /// Put the reach-out nudge into Apple Reminders, due when the interval is up.
    ///
    /// Reminders rather than a local notification (Michael's call): a notification
    /// fires once and vanishes, whereas a reminder ALSO sits in his Reminders list
    /// until he ticks it off. It survives the actual failure mode, which was never
    /// noticing in the first place.
    private func scheduleFollowUpReminder() async {
        guard item.followUpEnabled else { return }
        let base = item.lastInteractionDate ?? Date()
        let due = Calendar.current.date(byAdding: .day, value: item.followUpIntervalDays, to: base) ?? Date()
        let who = item.filingName.isEmpty ? "this contact" : item.filingName
        let ok = await EventKitService.addReminder(
            title: "Reach out to \(who)",
            due: due,
            notes: "Every \(item.followUpIntervalDays) days — set in Lighthouse.",
            listName: "Lighthouse")
        followUpStatus = ok
            ? "Reminder set for \(due.formatted(date: .abbreviated, time: .omitted))."
            : "Couldn't add it to Reminders — check Lighthouse's Reminders access in Settings."
    }

    private var overdueText: String {
        if let last = item.lastInteractionDate {
            let days = Calendar.current.dateComponents([.day], from: last, to: Date()).day ?? 0
            return "Overdue — last contact \(days) day\(days == 1 ? "" : "s") ago"
        }
        return "Overdue — no contact logged yet"
    }

    // MARK: - 010a Interaction log

    private var interactionBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Interactions")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button { interactionSheet = .add } label: {
                    Label("Log", systemImage: "plus.circle.fill").font(.system(size: 18, weight: .semibold))
                }
                .buttonStyle(.plain)
            }
            // Quick-add: one tap logs an interaction right now (dated now, no note).
            // The "Log" button above still opens the full sheet for a note or a
            // back-dated entry.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(quickTags) { tag in quickLogButton(tag) }
                }
            }
            if item.interactions.isEmpty {
                Text("No interactions logged yet.").font(.system(size: 18)).foregroundStyle(.secondary)
            } else {
                Text("Tap a quick button to log now · long-press an entry to add a note or fix the date")
                    .font(.system(size: 18)).foregroundStyle(.tertiary)
                ForEach(item.interactions) { entry in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: icon(for: entry)).foregroundStyle(.blue)
                            .frame(width: 22)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(label(for: entry)).font(.system(size: 18, weight: .semibold))
                            if !entry.note.isEmpty {
                                Text(entry.note).font(.system(size: 18))
                            }
                            Text(entry.date, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                                .font(.system(size: 18)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button(role: .destructive) {
                            pendingDelete = entry
                        } label: { Image(systemName: "trash").font(.system(size: 16)) }
                        .buttonStyle(.plain)
                    }
                    // Long-press the logged entry to reopen it for a note or a
                    // date/time adjustment (roadmap 010a refinement).
                    .contentShape(Rectangle())
                    .onLongPressGesture { interactionSheet = .edit(entry) }
                }
            }
        }
        .sheet(item: $interactionSheet) { mode in
            switch mode {
            case .add:
                InteractionSheet(title: "Log Interaction", action: "Add") { item.addInteraction($0) }
            case .edit(let entry):
                InteractionSheet(initial: entry, title: "Edit Interaction", action: "Save") { item.updateInteraction($0) }
            case .editTag(let tag):
                QuickTagEditSheet(tag: tag) { saved in updateTag(saved) }
            }
        }
    }

    /// Persist an edited quick tag to the CloudKit-synced marker. First freezes
    /// every past interaction of this type onto its OLD label/icon, so the
    /// rename/re-icon doesn't rewrite history — only future logs get the new
    /// look. `typeKey` is preserved (matched by id).
    private func updateTag(_ tag: QuickTag) {
        let marker = VaultMetadata.canonical(in: modelContext)
        var tags = QuickTagStore.load(marker.quickTagsJSON)
        guard let i = tags.firstIndex(where: { $0.id == tag.id }) else { return }
        let old = tags[i]
        freezePastInteractions(ofType: old.typeKey, label: old.label, iconName: old.iconName)
        tags[i] = tag
        marker.quickTagsJSON = QuickTagStore.encode(tags)
    }

    /// Remove a quick tag from the CloudKit-synced marker. First freezes every
    /// past interaction of this type onto the tag's current label/icon, so
    /// deleting the tag leaves history untouched (it keeps its name + glyph
    /// instead of degrading to the raw type + generic dot).
    private func deleteTag(_ tag: QuickTag) {
        freezePastInteractions(ofType: tag.typeKey, label: tag.label, iconName: tag.iconName)
        let marker = VaultMetadata.canonical(in: modelContext)
        var tags = QuickTagStore.load(marker.quickTagsJSON)
        tags.removeAll { $0.id == tag.id }
        marker.quickTagsJSON = QuickTagStore.encode(tags)
    }

    /// Snapshot the given label/icon onto every not-yet-frozen interaction of
    /// `typeKey`, across ALL contacts (quick tags are app-wide, so a tag edit
    /// could otherwise change entries on any contact). Only fills entries whose
    /// snapshot is still nil — never overwrites an existing snapshot — and only
    /// writes contacts that actually changed. Additive display metadata only; no
    /// deletions.
    private func freezePastInteractions(ofType typeKey: String, label: String, iconName: String) {
        let all = (try? modelContext.fetch(FetchDescriptor<VaultItem>())) ?? []
        for contact in all {
            var list = contact.interactions
            var changed = false
            for idx in list.indices where list[idx].type == typeKey && list[idx].label == nil {
                list[idx].label = label
                list[idx].iconName = iconName
                changed = true
            }
            if changed { contact.interactions = list }
        }
    }

    /// A single one-tap quick-log button (logs the tag's type at the current moment).
    private func quickLogButton(_ tag: QuickTag) -> some View {
        Button {
            item.addInteraction(Interaction(type: tag.typeKey))
        } label: {
            Label(tag.label, systemImage: tag.iconName).font(.system(size: 18, weight: .medium))
        }
        .buttonStyle(.bordered)
        .buttonBorderShape(.capsule)
        // Long-press (right-click on Mac) a quick tag to edit its name/icon —
        // routed through the single interaction-sheet channel, not a second sheet.
        .contextMenu {
            Button { interactionSheet = .editTag(tag) } label: {
                Label("Edit Tag…", systemImage: "pencil")
            }
            // No confirmation dialog — the long-press to reach this menu is
            // friction enough (Michael, 2026-07-10).
            Button(role: .destructive) { deleteTag(tag) } label: {
                Label("Delete Tag", systemImage: "trash")
            }
        }
    }

    /// Icon for a logged interaction — its frozen snapshot if it has one,
    /// otherwise the matching quick tag's icon live, else a generic dot.
    private func icon(for entry: Interaction) -> String {
        entry.iconName ?? QuickTagStore.tag(forType: entry.type, in: quickTags)?.iconName ?? "circle"
    }

    /// Display name for a logged interaction — its frozen snapshot if it has
    /// one, otherwise the matching quick tag's label live, else the raw type
    /// title-cased (graceful if the tag was removed).
    private func label(for entry: Interaction) -> String {
        entry.label ?? QuickTagStore.tag(forType: entry.type, in: quickTags)?.label ?? entry.type.capitalized
    }

    // MARK: - 010b Significant dates

    private var datesBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Dates & Reminders")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button { dateSheet = .add } label: {
                    Label("Add", systemImage: "plus.circle.fill").font(.system(size: 18, weight: .semibold))
                }
                .buttonStyle(.plain)
            }
            calendarChoice
            if item.significantDates.isEmpty {
                Text("No dates yet.").font(.system(size: 18)).foregroundStyle(.secondary)
            } else {
                Text("Long-press an entry to edit or delete it")
                    .font(.system(size: 18)).foregroundStyle(.tertiary)
                ForEach(item.significantDates) { d in
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            // The kind reads first — an appointment and a yearly
                            // "due" are different animals and must be tellable
                            // apart at a glance (Michael, 2026-08-19).
                            Label(d.kind.displayName, systemImage: d.kind.iconName)
                                .font(.system(size: 18, weight: .semibold))
                                .foregroundStyle(.secondary)
                            if !d.label.isEmpty {
                                Text(d.label).font(.system(size: 18, weight: .semibold))
                            }
                            Text(d.date, format: .dateTime.month(.abbreviated).day().year().hour().minute())
                                .font(.system(size: 18)).foregroundStyle(.secondary)
                            + Text(d.recurring ? " · yearly" : "").font(.system(size: 18)).foregroundStyle(.secondary)
                            if !d.note.isEmpty {
                                Text(d.note).font(.system(size: 18))
                            }
                            if d.kind == .appointment, d.effectiveAttendance != .unknown {
                                Label(d.effectiveAttendance.displayName,
                                      systemImage: d.effectiveAttendance.iconName)
                                    .font(.system(size: 18, weight: .medium))
                                    .foregroundStyle(d.effectiveAttendance == .attended ? .green : .secondary)
                            }
                            if let reminder = d.reminderDescription {
                                Label(reminder, systemImage: "bell.fill")
                                    .font(.system(size: 18)).foregroundStyle(.blue)
                            }
                        }
                        Spacer()
                        // Appointments carry a meeting summary — what came out of
                        // it, captured on the appointment itself.
                        if d.kind == .appointment {
                            Button { summaryFor = d } label: {
                                Image(systemName: d.hasSummary ? "text.document.fill" : "square.and.pencil")
                                    .font(.system(size: 19))
                            }
                            .buttonStyle(.plain)
                        }
                        Button { Task { await addDateToCalendar(d) } } label: {
                            Image(systemName: "calendar.badge.plus").font(.system(size: 19))
                        }
                        .buttonStyle(.plain)
                    }
                    // Long-press (right-click on Mac) to edit or delete — no trashcan,
                    // no delete confirmation (Michael, 2026-07-11; matches quick-tags).
                    .contentShape(Rectangle())
                    .contextMenu {
                        Button { dateSheet = .edit(d) } label: {
                            Label("Edit…", systemImage: "pencil")
                        }
                        Button(role: .destructive) { deleteDate(d) } label: {
                            Label("Delete", systemImage: "trash")
                        }
                    }
                }
            }
            if let dateStatus {
                Text(dateStatus).font(.system(size: 18)).foregroundStyle(.secondary)
            }
        }
        .sheet(item: $dateSheet) { mode in
            switch mode {
            case .add:
                SignificantDateSheet(title: "New Date", action: "Add") { saveDate($0) }
            case .edit(let d):
                SignificantDateSheet(initial: d, title: "Edit Date", action: "Save") { saveDate($0) }
            }
        }
    }

    /// Add or update a significant date (matched by id), then (re)schedule its
    /// local reminder. Reports the outcome in `dateStatus`.
    private func saveDate(_ d: SignificantDate) {
        var list = item.significantDates
        if let idx = list.firstIndex(where: { $0.id == d.id }) { list[idx] = d } else { list.append(d) }
        item.significantDates = list
        Task {
            let result = await NotificationService.schedule(for: d, contactName: item.title)
            switch result {
            case .scheduled: dateStatus = "Reminder set \(d.reminderDescription?.lowercased() ?? "")."
            case .cleared:   dateStatus = nil
            case .denied:    dateStatus = "Enable notifications for Lighthouse in Settings to get reminders."
            case .past:      dateStatus = "That reminder time has already passed — no notification set."
            }
        }
    }

    private func deleteDate(_ d: SignificantDate) {
        NotificationService.cancel(id: d.id)
        item.significantDates.removeAll { $0.id == d.id }
    }

    private func addDateToCalendar(_ d: SignificantDate) async {
        // Only real data — the user's label and the contact name, joined if present.
        let title = [d.label.trimmingCharacters(in: .whitespaces), item.filingName]
            .filter { !$0.isEmpty }.joined(separator: " — ")

        // Route by KIND, which is the whole point of typing the entry: an
        // appointment occupies time and belongs in Calendar; a recurring "due"
        // is a task to do and belongs in Reminders. The user picks the kind once
        // at creation and never thinks about routing again.
        if d.kind.isTask {
            let ok = await EventKitService.addReminder(
                title: title, due: d.date, notes: d.note, listName: "Lighthouse")
            dateStatus = ok
                ? "Added \"\(title)\" to Reminders."
                : "Couldn't add — check Reminders access in Settings."
        } else {
            let ok = await EventKitService.addEvent(
                title: title, date: d.date, durationMinutes: 0, notes: d.note,
                annualRecurring: d.recurring,
                // Remembered per contact: the vet's dates land in his Vet
                // calendar, the doctor's in the doctor calendar.
                calendarIdentifier: item.preferredCalendarID.isEmpty ? nil : item.preferredCalendarID)
            dateStatus = ok
                ? "Added \"\(title)\" to Calendar."
                : "Couldn't add — check Calendar access in Settings."
        }
    }

    /// Per-contact calendar picker — shown with the dates block so the choice
    /// sits next to the thing it governs. Set once, then every appointment for
    /// this contact goes to the same place without being asked again.
    @ViewBuilder
    private var calendarChoice: some View {
        if !availableCalendars.isEmpty {
            Picker("Calendar", selection: Binding(
                get: { item.preferredCalendarID },
                set: { item.preferredCalendarID = $0 }
            )) {
                Text("Lighthouse").tag("")
                ForEach(availableCalendars, id: \.calendarIdentifier) { cal in
                    Text(cal.title).tag(cal.calendarIdentifier)
                }
            }
            .font(.system(size: 18))
        }
    }
}

// MARK: - Interaction sheet (log new / edit existing)

/// Which mode the single interaction sheet is in — one channel for both "Log"
/// and "Edit" so we never stack two sheets on the same view (the four-stacked-
/// sheets bug lesson). Identifiable so it drives `.sheet(item:)`.
enum InteractionSheetMode: Identifiable {
    case add
    case edit(Interaction)
    case editTag(QuickTag)

    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let entry): return entry.id.uuidString
        case .editTag(let tag): return "tag-" + tag.id.uuidString
        }
    }
}

/// Log a new interaction or edit an existing one. Seeded from `initial`;
/// on confirm it hands the (possibly edited) entry back via `onSave`, which
/// decides add-vs-update. The "When" picker covers date AND time.
private struct InteractionSheet: View {
    let title: String
    let action: String
    let onSave: (Interaction) -> Void
    @Query private var vaultMeta: [VaultMetadata]
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss
    @State private var entry: Interaction
    @State private var addingTag: QuickTag?

    init(initial: Interaction = Interaction(),
         title: String = "Log Interaction",
         action: String = "Add",
         onSave: @escaping (Interaction) -> Void) {
        self.title = title
        self.action = action
        self.onSave = onSave
        _entry = State(initialValue: initial)
    }

    /// Type choices = the user's quick tags, plus the entry's current type if its
    /// tag was removed (so it stays selectable when editing). No catch-all "Other" —
    /// a new tag is created inline with the "New tag…" button.
    private var typeOptions: [(key: String, label: String)] {
        var opts = QuickTagStore.load(VaultMetadata.quickTagsJSON(from: vaultMeta)).map { (key: $0.typeKey, label: $0.label) }
        if !entry.type.isEmpty && !opts.contains(where: { $0.key == entry.type }) {
            opts.append((key: entry.type, label: entry.type.capitalized))
        }
        return opts
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Type", selection: $entry.type) {
                    ForEach(typeOptions, id: \.key) { opt in Text(opt.label).tag(opt.key) }
                }
                Button { addingTag = QuickTag() } label: {
                    Label("New tag…", systemImage: "plus.circle")
                }
                DatePicker("When", selection: $entry.date)
                Section("Note") {
                    TextEditor(text: $entry.note).frame(minHeight: 100)
                }
            }
            #if os(macOS)
            .formStyle(.grouped).frame(minWidth: 420, minHeight: 420)
            #endif
            .resizingNavigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action) { onSave(entry); dismiss() }.fontWeight(.semibold)
                }
            }
            .sheet(item: $addingTag) { newTag in
                QuickTagEditSheet(tag: newTag) { saved in addTag(saved) }
            }
        }
    }

    /// Create a brand-new quick tag from this sheet and select it, so the user
    /// doesn't have to leave and open the (…) → Quick tags editor first. Writes
    /// to the CloudKit-synced marker (same store the editor uses).
    private func addTag(_ tag: QuickTag) {
        let marker = VaultMetadata.canonical(in: modelContext)
        var tags = QuickTagStore.load(marker.quickTagsJSON)
        tags.append(tag)
        marker.quickTagsJSON = QuickTagStore.encode(tags)
        entry.type = tag.typeKey
    }
}

/// Add or edit a significant date — one `.sheet(item:)` channel for both, so we
/// never stack sheets on the same view. Identifiable to drive the sheet.
enum SignificantDateSheetMode: Identifiable {
    case add
    case edit(SignificantDate)
    var id: String {
        switch self {
        case .add: return "add"
        case .edit(let d): return d.id.uuidString
        }
    }
}

private struct SignificantDateSheet: View {
    let title: String
    let action: String
    let onSave: (SignificantDate) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var value: SignificantDate

    init(initial: SignificantDate = SignificantDate(),
         title: String = "New Date",
         action: String = "Add",
         onSave: @escaping (SignificantDate) -> Void) {
        self.title = title
        self.action = action
        self.onSave = onSave
        _value = State(initialValue: initial)
    }

    var body: some View {
        NavigationStack {
            Form {
                Picker("Kind", selection: $value.kind) {
                    ForEach(DateKind.allCases) { k in
                        Label(k.displayName, systemImage: k.iconName).tag(k)
                    }
                }
                TextField("Label (Rabies due, Check-up…)", text: $value.label)
                DatePicker("Date & time", selection: $value.date,
                           displayedComponents: [.date, .hourAndMinute])
                Toggle("Repeats yearly", isOn: $value.recurring)
                Picker("Remind me", selection: $value.reminderLeadMinutes) {
                    ForEach(SignificantDate.leadOptions, id: \.minutes) { opt in
                        Text(opt.label).tag(opt.minutes)
                    }
                }
                Section("Notes") {
                    TextEditor(text: $value.note).frame(minHeight: 80)
                }
            }
            #if os(macOS)
            .formStyle(.grouped).frame(minWidth: 420, minHeight: 420)
            #endif
            .resizingNavigationTitle(title)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action) { onSave(value); dismiss() }.fontWeight(.semibold)
                }
            }
        }
    }
}
