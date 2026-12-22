import Foundation
import VaultSyncCore

/// Stands in for Apple Health in demo mode. It reads bundled sample values and keeps saved weights in memory only.
@MainActor
final class DemoHealth: HealthProviding {
    private let values: [Day: HealthSummary]
    private var saved: [Day: Double] = [:]
    private let timeZone = TimeZone.current

    init(_ days: [DemoDay]) { values = Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0.health) }) }

    func requestAccess(summary: Bool, weight: Bool) async throws {}

    func readableSince(summary: Bool) async throws -> Date? { nil }

    func weight(on interval: DateInterval) async throws -> HealthWeight? {
        let day = Day(date: interval.start, timeZone: timeZone)
        if let kg = saved[day] { return HealthWeight(kg: kg, isOurs: true) }
        return values[day]?.weightKg.map { HealthWeight(kg: $0, isOurs: false) }
    }

    func saveWeight(_ kg: Double, day: Day, at time: Date) async throws { saved[day] = kg }

    func summary(on interval: DateInterval, sleepWindow: DateInterval, weight: HealthWeight?) async throws -> HealthSummary {
        var summary = values[Day(date: interval.start, timeZone: timeZone)] ?? HealthSummary()
        summary.weightKg = weight?.kg
        return summary
    }
}

/// The sample notes folder and its own sync state. Both live in the app's container and are never the user's real folder.
struct DemoSpace {
    private static let root = URL.applicationSupportDirectory.appending(path: "demo")

    let notes = root.appending(path: "notes")
    let stateFile = root.appending(path: "state.json")
    let health: DemoHealth

    @MainActor
    static func create() throws -> DemoSpace {
        try reset()
        let days = DemoData.sample(endingOn: Day(date: .now, timeZone: .current))
        try FileManager.default.createDirectory(at: root.appending(path: "notes"), withIntermediateDirectories: true)
        for day in days {
            try Data(day.note.utf8).write(to: root.appending(path: "notes/\(DemoData.fileName(day.day))"), options: [.atomic, .completeFileProtection])
        }
        let space = DemoSpace(health: DemoHealth(days))
        var settings = Settings()
        settings.healthToNote = true
        settings.weight = true
        try StateStore(url: space.stateFile).save(StoredState(settings: settings))
        return space
    }

    static func reset() throws {
        if FileManager.default.fileExists(atPath: root.path) { try FileManager.default.removeItem(at: root) }
    }

    func files() throws -> [(name: String, text: String)] {
        try FileManager.default.contentsOfDirectory(at: notes, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "md" }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .map { ($0.lastPathComponent, String(decoding: try Data(contentsOf: $0), as: UTF8.self)) }
    }
}
