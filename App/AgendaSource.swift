import EventKit
import Foundation
import VaultSyncCore

enum AgendaError: LocalizedError {
    case calendarDenied, remindersDenied, remindersUnavailable

    var errorDescription: String? {
        switch self {
        case .calendarDenied: "Calendar access is off. Allow it in Settings or switch the source off."
        case .remindersDenied: "Reminders access is off. Allow it in Settings or switch the source off."
        case .remindersUnavailable: "Reminders could not be read."
        }
    }
}

/// Reads only. Missing access is an error, so it can never look like an empty day.
@MainActor
struct AgendaSource {
    private let store = EKEventStore()

    func requestAccess(calendar: Bool, reminders: Bool) async throws {
        if calendar, try await !store.requestFullAccessToEvents() { throw AgendaError.calendarDenied }
        if reminders, try await !store.requestFullAccessToReminders() { throw AgendaError.remindersDenied }
    }

    func events(on interval: DateInterval, titles: Bool, timeZone: TimeZone) throws -> [EventLine] {
        guard EKEventStore.authorizationStatus(for: .event) == .fullAccess else { throw AgendaError.calendarDenied }
        let clock = DateFormatter()
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.timeZone = timeZone
        clock.dateFormat = "HH:mm"
        return store.events(matching: store.predicateForEvents(withStart: interval.start, end: interval.end, calendars: nil))
            .filter { $0.status != .canceled }
            .sorted { ($0.isAllDay ? 0 : 1, $0.startDate, $0.title ?? "") < ($1.isAllDay ? 0 : 1, $1.startDate, $1.title ?? "") }
            .map { event in
                let start = max(event.startDate, interval.start), end = min(event.endDate, interval.end)
                return EventLine(time: event.isAllDay ? nil : "\(clock.string(from: start))-\(clock.string(from: end))",
                                 title: titles ? event.title ?? "Untitled" : nil)
            }
    }

    /// Reminders due or completed on each day.
    func reminders(timeZone: TimeZone) async throws -> [Day: [ReminderLine]] {
        guard EKEventStore.authorizationStatus(for: .reminder) == .fullAccess else { throw AgendaError.remindersDenied }
        let predicate = store.predicateForReminders(in: nil)
        let rows: [(Day, ReminderLine)]? = await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { @Sendable found in
                continuation.resume(returning: found?.compactMap { item in
                    let due = item.dueDateComponents.flatMap { parts -> Day? in
                        guard let y = parts.year, let m = parts.month, let d = parts.day else { return nil }
                        return Day(String(format: "%04d-%02d-%02d", y, m, d))
                    }
                    let completed = item.completionDate.map { Day(date: $0, timeZone: timeZone) }
                    guard let day = completed ?? due else { return nil }
                    return (day, ReminderLine(title: item.title ?? "Untitled", done: item.isCompleted))
                })
            }
        }
        guard let rows else { throw AgendaError.remindersUnavailable }
        return Dictionary(grouping: rows, by: \.0).mapValues { $0.map(\.1).sorted { $0.title < $1.title } }
    }
}
