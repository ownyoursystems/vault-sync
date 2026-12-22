import Foundation
import VaultSyncCore

struct DayPlan: Identifiable {
    let day: Day
    let url: URL
    let original: Data
    var updated: Data
    var healthWeight: HealthWeight?
    var weight: WeightAction = .none
    /// Plain-language changes for the preview.
    var changes: [String] = []
    /// Things left alone because they are unclear.
    var notices: [String] = []

    var id: String { day.description }
    var hasWork: Bool {
        switch weight {
        case .none, .conflict: updated != original
        default: true
        }
    }
}

struct Preview {
    var days: [DayPlan] = []
    var notices: [String] = []
    var changeCount: Int { days.reduce(0) { $0 + $1.changes.count } }
}

struct SyncReport {
    var applied = 0
    var problems: [String] = []
}

enum SyncError: LocalizedError {
    case automaticOff, needsFirstReview, needsAgreement

    var errorDescription: String? {
        switch self {
        case .automaticOff: "Automatic sync is off. Open Vault Sync to switch it on."
        case .needsFirstReview: "Review and apply the first weight change in the app before using automatic sync."
        case .needsAgreement: "Open Vault Sync and read the privacy information first."
        }
    }
}

@MainActor
final class SyncEngine {
    private let store: StateStore
    private let health: any HealthProviding
    private let agenda = AgendaSource()
    /// Set only in demo mode: the sample folder inside the app's own container.
    private let demoFolder: URL?
    private let timeZone = TimeZone.current
    private static var busy = false

    init() {
        store = StateStore()
        health = HealthSource()
        demoFolder = nil
    }

    init(demo space: DemoSpace) {
        store = StateStore(url: space.stateFile)
        health = space.health
        demoFolder = space.notes
    }

    private func requireAgreement(_ settings: Settings) throws {
        if demoFolder == nil && !settings.hasAgreed { throw SyncError.needsAgreement }
    }

    private func open<T>(_ settings: Settings, _ work: (Vault) async throws -> T) async throws -> T {
        if let demoFolder { return try await work(Vault(folder: demoFolder)) }
        return try await Vault.open(settings.bookmark, work)
    }

    func load() throws -> StoredState { try store.load() }
    func save(_ settings: Settings) throws {
        var state = try store.load()
        state.settings = settings
        try store.save(state)
    }

    func requestAccess(_ settings: Settings) async throws {
        try requireAgreement(settings)
        try await health.requestAccess(summary: settings.healthToNote, weight: settings.weight)
        try await agenda.requestAccess(calendar: settings.calendar, reminders: settings.reminders)
    }

    func preview() async throws -> Preview {
        let state = try store.load()
        try requireAgreement(state.settings)
        return try await open(state.settings) { try await self.plan(in: $0, state: state) }
    }

    func apply(_ preview: Preview) async throws -> SyncReport {
        guard !Self.busy else { return SyncReport() }
        Self.busy = true
        defer { Self.busy = false }
        let settings = try store.load().settings
        try requireAgreement(settings)
        return try await open(settings) { vault in
            var report = SyncReport()
            for day in preview.days where day.hasWork {
                do {
                    try await self.apply(day, in: vault)
                    report.applied += 1
                } catch {
                    report.problems.append("\(day.day): \(error.localizedDescription)")
                }
            }
            return report
        }
    }

    /// Used by the Shortcuts action. Applies clear changes only; unclear ones stay for the app.
    func runAutomatically() async throws -> SyncReport {
        let settings = try store.load().settings
        try requireAgreement(settings)
        guard settings.automatic else { throw SyncError.automaticOff }
        // Fetch edits from the Mac first, then send the result. The notes are synced even if the Mac is away.
        let links = LinkEngine()
        let before = await links.syncAll()
        let preview = try await preview()
        let writesHealth = preview.days.contains { if case .writeHealth = $0.weight { true } else { false } }
        if writesHealth && !settings.confirmedHealthWrite { throw SyncError.needsFirstReview }
        var report = try await apply(preview)
        report.problems += before + (await links.syncAll()).filter { !before.contains($0) }
        report.problems += preview.notices + preview.days.flatMap { day in day.notices.map { "\(day.day): \($0)" } }
        return report
    }

    private func plan(in vault: Vault, state: StoredState) async throws -> Preview {
        let settings = state.settings
        let notes = try vault.dailyNotes()
        let today = Day(date: .now, timeZone: timeZone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let wanted = (0..<settings.days).compactMap { calendar.date(byAdding: .day, value: -$0, to: .now) }.map { Day(date: $0, timeZone: timeZone) }

        var preview = Preview()
        let copyHealth = mayCopyHealth(to: vault)
        if !copyHealth && (settings.healthToNote || settings.weight) {
            preview.notices.append("This folder is in iCloud. Apple does not allow apps to store health data there, so nothing is copied from Health to notes. Weight from notes can still be saved to Health.")
        }
        let reminders = settings.reminders ? try await agenda.reminders(timeZone: timeZone) : [:]

        let usesHealth = settings.weight || (settings.healthToNote && copyHealth)
        let readableSince = usesHealth ? try await health.readableSince(summary: settings.healthToNote && copyHealth) : nil

        for day in wanted {
            if notes.duplicates.contains(day) { preview.notices.append("\(day): more than one note has this date. Skipped."); continue }
            if notes.notDownloaded.contains(day) { preview.notices.append("\(day): the note is not downloaded from iCloud. Skipped."); continue }
            guard let url = notes.files[day] else { continue }
            do {
                let data = try vault.read(url)
                var note = try Note(data: data)
                var plan = DayPlan(day: day, url: url, original: data, updated: data)
                let interval = day.interval(timeZone: timeZone)
                // Earlier by the sleep window, which starts the evening before.
                if usesHealth, let readableSince, day.sleepWindow(timeZone: timeZone).start < readableSince {
                    preview.notices.append("\(day): Health shares only newer data with this app. Skipped.")
                    continue
                }
                if usesHealth { plan.healthWeight = try await health.weight(on: interval) }
                if settings.weight { planWeight(&plan, &note, state: state, today: today, copyHealth: copyHealth) }

                var content = DayContent()
                if settings.healthToNote && copyHealth {
                    var weight = plan.healthWeight
                    if case .writeHealth(let kg) = plan.weight { weight = HealthWeight(kg: kg, isOurs: true) }
                    content.health = try await health.summary(on: interval, sleepWindow: day.sleepWindow(timeZone: timeZone), weight: weight)
                }
                if settings.calendar { content.events = try agenda.events(on: interval, titles: settings.showEventTitles, timeZone: timeZone) }
                if settings.reminders { content.reminders = reminders[day] ?? [] }
                try planSection(&plan, &note, content: content, unit: settings.unit)

                plan.updated = note.data
                if plan.hasWork || !plan.notices.isEmpty { preview.days.append(plan) }
            } catch let error as NoteError {
                preview.notices.append("\(day): \(Self.explain(error)) Skipped.")
            }
        }
        return preview
    }

    private func mayCopyHealth(to vault: Vault) -> Bool {
        #if ALLOW_HEALTH_IN_ICLOUD
        true
        #else
        !vault.isInICloud
        #endif
    }

    private func planWeight(_ plan: inout DayPlan, _ note: inout Note, state: StoredState, today: Day, copyHealth: Bool) {
        let settings = state.settings
        let typed: NoteWeight
        var raw: String?
        do {
            raw = try note.scalar(settings.weightKey)
            typed = raw.map { Weight.parse($0, unit: settings.unit).map(NoteWeight.value) ?? .unreadable } ?? .missing
        } catch {
            typed = .unreadable
        }
        plan.weight = WeightPlanner.plan(note: typed, health: plan.healthWeight, base: state.weights[plan.id], day: plan.day, today: today)
        let show = { (kg: Double) in "\(Weight.format(kg, unit: settings.unit)) \(settings.unit.rawValue)" }
        switch plan.weight {
        case .none: break
        case .recordBase(let kg): plan.changes.append("Remember that both sides hold \(show(kg)). Nothing is written to the note or Health")
        case .clearBase: plan.changes.append("Forget the last synced weight: both sides are empty")
        case .writeHealth(let kg): plan.changes.append("Save weight \(show(kg)) to Health")
        case .writeNote(let kg):
            guard copyHealth else { plan.weight = .none; return }
            do {
                let value = Weight.format(kg, unit: settings.unit)
                if let raw { try note.update(settings.weightKey, from: raw, to: value) } else { try note.fill(settings.weightKey, with: value) }
                plan.changes.append("Write weight \(show(kg)) to the note")
            } catch {
                plan.weight = .conflict(.unreadable)
                plan.notices.append(Self.explain(.unreadable))
            }
        case .conflict(let reason): plan.notices.append(Self.explain(reason))
        }
    }

    private func planSection(_ plan: inout DayPlan, _ note: inout Note, content: DayContent, unit: WeightUnit) throws {
        guard content != DayContent() else { return }
        let existing = try note.section()
        guard let rendered = SectionRenderer.render(content, unit: unit) ?? existing.map({ _ in "" }), existing != rendered else { return }
        // Revoked Health access looks like "no data". Do not let it erase what is already in the note.
        if content.health != nil, existing?.contains("### Health") == true, !rendered.contains("### Health") {
            plan.notices.append("Health returned no data, but the note has some. Check access in the Health app. Section left as it is.")
            return
        }
        try note.setSection(rendered)
        plan.changes.append("\(existing == nil ? "Add" : "Update") section:\n\(rendered.isEmpty ? "(empty)" : rendered)")
    }

    private func apply(_ plan: DayPlan, in vault: Vault) async throws {
        guard try vault.read(plan.url) == plan.original else { throw VaultError.changed }
        if plan.weight != .none, try await health.weight(on: plan.day.interval(timeZone: timeZone)) != plan.healthWeight { throw VaultError.changed }

        if case .writeHealth(let kg) = plan.weight {
            guard try vault.read(plan.url) == plan.original else { throw VaultError.changed }
            try await health.saveWeight(kg, day: plan.day, at: plan.day.sampleTime(now: .now, timeZone: timeZone))
        }
        if plan.updated != plan.original { try vault.write(plan.updated, to: plan.url, replacing: plan.original) }

        var state = try store.load()
        switch plan.weight {
        case .writeHealth(let kg):
            state.weights[plan.id] = WeightBase(kg: kg)
            state.settings.confirmedHealthWrite = true
        case .writeNote(let kg), .recordBase(let kg): state.weights[plan.id] = WeightBase(kg: kg)
        case .clearBase: state.weights[plan.id] = nil
        case .none, .conflict: return
        }
        try store.save(state)
    }

    private static func explain(_ error: NoteError) -> String {
        switch error {
        case .notUTF8: "The note is not UTF-8 text."
        case .unclosedFrontmatter: "The note's properties block has no end."
        case .duplicateKey: "The weight property appears twice."
        case .unreadableValue: "The weight property could not be read."
        case .brokenMarkers: "The vault-sync markers are incomplete or repeated."
        }
    }

    private static func explain(_ conflict: WeightConflict) -> String {
        switch conflict {
        case .unreadable: "The weight in the note is not a plain number in the allowed range."
        case .future: "Weight in a future note is ignored."
        case .different: "Weight differs between the note and Health. Make them equal to continue."
        case .bothChanged: "Weight changed in both places. Make them equal to continue."
        case .removedFromNote: "Weight was removed from the note but is still in Health."
        case .removedFromHealth: "Weight was removed from Health but is still in the note."
        case .otherAppOwnsSample: "The weight in Health comes from another app, so it is not replaced."
        }
    }
}
