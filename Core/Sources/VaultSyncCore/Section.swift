import Foundation

public struct HealthSummary: Equatable, Sendable {
    public var steps: Int?, sleepMinutes: Int?, restingHeartRate: Int?, hrv: Int?, weightKg: Double?
    public init(steps: Int? = nil, sleepMinutes: Int? = nil, restingHeartRate: Int? = nil, hrv: Int? = nil, weightKg: Double? = nil) {
        self.steps = steps
        self.sleepMinutes = sleepMinutes
        self.restingHeartRate = restingHeartRate
        self.hrv = hrv
        self.weightKg = weightKg
    }
}

public struct EventLine: Equatable, Sendable {
    /// `HH:mm-HH:mm`, or nil for an all-day event.
    public let time: String?
    /// Nil in busy mode.
    public let title: String?
    public init(time: String?, title: String?) { (self.time, self.title) = (time, title) }
}

public struct ReminderLine: Equatable, Sendable {
    public let title: String
    public let done: Bool
    public init(title: String, done: Bool) { (self.title, self.done) = (title, done) }
}

/// Nil means "switched off or unavailable"; an empty list means "read, and there is nothing".
public struct DayContent: Equatable, Sendable {
    public var health: HealthSummary?, events: [EventLine]?, reminders: [ReminderLine]?
    public init(health: HealthSummary? = nil, events: [EventLine]? = nil, reminders: [ReminderLine]? = nil) {
        self.health = health
        self.events = events
        self.reminders = reminders
    }
}

public enum SectionRenderer {
    /// Titles come from other people. They must not create links, embeds, HTML, comments or new lines.
    public static func clean(_ text: String) -> String {
        let flat = text.unicodeScalars.map { scalar -> Character in
            let category = scalar.properties.generalCategory
            let breaks = [.control, .lineSeparator, .paragraphSeparator, .format].contains(category)
            return breaks ? " " : Character(scalar)
        }
        var result = ""
        for character in String(flat).split(separator: " ").joined(separator: " ").prefix(200) {
            if "\\`*_[]<>#|%!$=~^".contains(character) { result.append("\\") }
            result.append(character)
        }
        return result
            .replacingOccurrences(of: "://", with: ":\\//")
            .replacingOccurrences(of: "vault-sync:", with: "vault-sync\\:")
            .replacingOccurrences(of: "::", with: ":\\:")
    }

    public static func render(_ content: DayContent, unit: WeightUnit) -> String? {
        var blocks: [String] = []
        if let health = content.health {
            var lines: [String] = []
            if let kg = health.weightKg { lines.append("- Weight: \(Weight.format(kg, unit: unit)) \(unit.rawValue)") }
            if let steps = health.steps { lines.append("- Steps: \(steps)") }
            if let sleep = health.sleepMinutes { lines.append("- Sleep: \(sleep / 60) h \(sleep % 60) min") }
            if let rate = health.restingHeartRate { lines.append("- Resting heart rate: \(rate) bpm") }
            if let hrv = health.hrv { lines.append("- HRV: \(hrv) ms") }
            if !lines.isEmpty { blocks.append("### Health\n" + lines.joined(separator: "\n")) }
        }
        if let events = content.events, !events.isEmpty {
            blocks.append("### Calendar\n" + events.map { event in
                "- \(event.time ?? "All day"): \(event.title.map(clean) ?? "Busy")"
            }.joined(separator: "\n"))
        }
        if let reminders = content.reminders, !reminders.isEmpty {
            blocks.append("### Reminders\n" + reminders.map { "- [\($0.done ? "x" : " ")] \(clean($0.title))" }.joined(separator: "\n"))
        }
        return blocks.isEmpty ? nil : blocks.joined(separator: "\n\n")
    }

    /// Sleep from several devices overlaps. Count each minute once.
    public static func mergedMinutes(_ intervals: [DateInterval]) -> Int {
        var total = 0.0
        var current: DateInterval?
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            if let open = current, interval.start <= open.end {
                current = DateInterval(start: open.start, end: max(open.end, interval.end))
            } else {
                total += current?.duration ?? 0
                current = interval
            }
        }
        return Int(((total + (current?.duration ?? 0)) / 60).rounded())
    }
}
