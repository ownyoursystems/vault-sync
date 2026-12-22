import Foundation

/// One sample day: the note as it starts, and the values a demo stands in for Apple Health.
public struct DemoDay: Equatable, Sendable {
    public let day: Day
    public let note: String
    public let health: HealthSummary
}

/// Synthetic sample notes and health values. Nothing here is real data.
public enum DemoData {
    public static let days = 3

    /// Newest first. The first note has a typed weight that Health lacks, the second has an empty weight that Health holds, the third has no weight at all.
    public static func sample(endingOn today: Day) -> [DemoDay] {
        let values: [(note: String, health: HealthSummary)] = [
            ("---\nweight: 71.2\ntags: [daily]\n---\n# Sample day\nMy own text stays as it is.\n",
             HealthSummary(steps: 8240, sleepMinutes: 432, restingHeartRate: 58, hrv: 46)),
            ("---\nweight:\ntags: [daily]\n---\n# Sample day\nA second sample note.\n",
             HealthSummary(steps: 6110, sleepMinutes: 405, restingHeartRate: 59, hrv: 43, weightKg: 71.6)),
            ("# Sample day\nA note without properties.\n",
             HealthSummary(steps: 10420, sleepMinutes: 468, restingHeartRate: 57, hrv: 49)),
        ]
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let end = calendar.date(from: DateComponents(year: today.year, month: today.month, day: today.day, hour: 12))!
        return values.enumerated().map { offset, value in
            let date = calendar.date(byAdding: .day, value: -offset, to: end)!
            return DemoDay(day: Day(date: date, timeZone: calendar.timeZone), note: value.note, health: value.health)
        }
    }

    public static func fileName(_ day: Day) -> String { "\(day).md" }
}
