import Foundation

public enum WeightUnit: String, Codable, CaseIterable, Sendable {
    case kg, lb
    var kilograms: Double { self == .kg ? 1 : 0.45359237 }
}

public enum Weight {
    public static let allowed = 20.0...400.0
    public static let tolerance = 0.05

    /// Accepts `70.5` and `70,5`. Anything else, including a unit suffix, is refused.
    public static func parse(_ text: String, unit: WeightUnit) -> Double? {
        guard text.range(of: #"^[0-9]{1,3}([.,][0-9]{1,3})?$"#, options: .regularExpression) != nil,
              let number = Double(text.replacingOccurrences(of: ",", with: ".")) else { return nil }
        let kg = number * unit.kilograms
        return allowed.contains(kg) ? kg : nil
    }

    public static func format(_ kg: Double, unit: WeightUnit) -> String {
        String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), kg / unit.kilograms)
    }

    public static func same(_ a: Double, _ b: Double) -> Bool { abs(a - b) <= tolerance + 1e-9 }
}

public enum NoteWeight: Equatable, Sendable {
    case missing
    case value(Double)
    case unreadable
}

public struct HealthWeight: Equatable, Sendable {
    public let kg: Double
    /// True only when this app wrote the sample.
    public let isOurs: Bool
    public init(kg: Double, isOurs: Bool) { (self.kg, self.isOurs) = (kg, isOurs) }
}

/// What both sides held after the last sync.
public struct WeightBase: Codable, Equatable, Sendable {
    public let kg: Double
    public init(kg: Double) { self.kg = kg }
}

public enum WeightConflict: Equatable, Sendable {
    case unreadable, future, different, bothChanged, removedFromNote, removedFromHealth, otherAppOwnsSample
}

public enum WeightAction: Equatable, Sendable {
    case none
    case recordBase(Double)
    /// Both sides are empty now, so a value typed later is a new one.
    case clearBase
    case writeHealth(Double)
    case writeNote(Double)
    case conflict(WeightConflict)
}

public enum WeightPlanner {
    public static func plan(note: NoteWeight, health: HealthWeight?, base: WeightBase?, day: Day, today: Day) -> WeightAction {
        let typed: Double?
        switch note {
        case .unreadable: return .conflict(.unreadable)
        case .missing: typed = nil
        case .value(let kg): typed = kg
        }
        if day > today { return typed == nil && health == nil ? .none : .conflict(.future) }

        guard let base else {
            switch (typed, health) {
            case (nil, nil): return .none
            case (let n?, nil): return .writeHealth(n)
            case (nil, let h?): return .writeNote(h.kg)
            case (let n?, let h?): return Weight.same(n, h.kg) ? .recordBase(n) : .conflict(.different)
            }
        }
        switch (typed, health) {
        case (nil, nil): return .clearBase
        case (nil, _?): return .conflict(.removedFromNote)
        case (_?, nil): return .conflict(.removedFromHealth)
        case (let n?, let h?):
            if Weight.same(n, h.kg) { return Weight.same(n, base.kg) ? .none : .recordBase(n) }
            let noteChanged = !Weight.same(n, base.kg), healthChanged = !Weight.same(h.kg, base.kg)
            if noteChanged && healthChanged { return .conflict(.bothChanged) }
            if noteChanged { return h.isOurs ? .writeHealth(n) : .conflict(.otherAppOwnsSample) }
            return .writeNote(h.kg)
        }
    }
}
