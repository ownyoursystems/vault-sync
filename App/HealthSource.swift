import Foundation
import HealthKit
import VaultSyncCore

enum HealthError: LocalizedError {
    case unavailable, writeNotAllowed

    var errorDescription: String? {
        switch self {
        case .unavailable: "Apple Health is not available on this device."
        case .writeNotAllowed: "Saving weight is not allowed. Change it in the Health app, under Sharing, Apps."
        }
    }
}

@MainActor
protocol HealthProviding {
    func requestAccess(summary: Bool, weight: Bool) async throws
    func readableSince(summary: Bool) async throws -> Date?
    func weight(on interval: DateInterval) async throws -> HealthWeight?
    func saveWeight(_ kg: Double, day: Day, at time: Date) async throws
    func summary(on interval: DateInterval, sleepWindow: DateInterval, weight: HealthWeight?) async throws -> HealthSummary
}

@MainActor
struct HealthSource: HealthProviding {
    private let store = HKHealthStore()
    private let mass = HKQuantityType(.bodyMass)
    private let sleep = HKCategoryType(.sleepAnalysis)

    func requestAccess(summary: Bool, weight: Bool) async throws {
        guard HKHealthStore.isHealthDataAvailable() else { throw HealthError.unavailable }
        var read: Set<HKObjectType> = []
        if summary || weight { read.insert(mass) }
        if summary {
            read.formUnion([HKQuantityType(.stepCount), HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN), sleep])
        }
        guard !read.isEmpty else { return }
        try await store.requestAuthorization(toShare: weight ? [mass] : [], read: read)
    }

    /// Since iOS 27 a person can share only recent data. Older days then look empty, although they may not be.
    func readableSince(summary: Bool) async throws -> Date? {
        guard #available(iOS 27.0, *) else { return nil }
        let types: Set<HKObjectType> = summary
            ? [mass, HKQuantityType(.stepCount), HKQuantityType(.restingHeartRate), HKQuantityType(.heartRateVariabilitySDNN), sleep]
            : [mass]
        return try await withCheckedThrowingContinuation { continuation in
            store.getEarliestAuthorizedSampleDate(for: types) { dates, error in
                if let dates { continuation.resume(returning: dates.values.max()) } else { continuation.resume(throwing: error ?? HealthError.unavailable) }
            }
        }
    }

    /// The latest weight sample that starts on this day.
    func weight(on interval: DateInterval) async throws -> HealthWeight? {
        let query = HKSampleQueryDescriptor(
            predicates: [.quantitySample(type: mass, predicate: day(interval))],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)], limit: 1)
        guard let sample = try await query.result(for: store).first else { return nil }
        return HealthWeight(kg: sample.quantity.doubleValue(for: .gramUnit(with: .kilo)),
                            isOurs: sample.sourceRevision.source == HKSource.default())
    }

    /// The sync identifier makes a correction replace our own earlier sample for that day.
    func saveWeight(_ kg: Double, day: Day, at time: Date) async throws {
        guard store.authorizationStatus(for: mass) == .sharingAuthorized else { throw HealthError.writeNotAllowed }
        let metadata: [String: Any] = [
            HKMetadataKeyWasUserEntered: true,
            HKMetadataKeySyncIdentifier: "vault-sync.weight.\(day)",
            HKMetadataKeySyncVersion: Int(Date.now.timeIntervalSince1970),
        ]
        let quantity = HKQuantity(unit: .gramUnit(with: .kilo), doubleValue: kg)
        try await store.save(HKQuantitySample(type: mass, quantity: quantity, start: time, end: time, metadata: metadata))
    }

    func summary(on interval: DateInterval, sleepWindow: DateInterval, weight: HealthWeight?) async throws -> HealthSummary {
        let perMinute = HKUnit.count().unitDivided(by: .minute())
        return HealthSummary(
            steps: try await statistic(.stepCount, .cumulativeSum, .count(), interval),
            sleepMinutes: try await sleepMinutes(in: sleepWindow),
            restingHeartRate: try await statistic(.restingHeartRate, .discreteAverage, perMinute, interval),
            hrv: try await statistic(.heartRateVariabilitySDNN, .discreteAverage, .secondUnit(with: .milli), interval),
            weightKg: weight?.kg)
    }

    private func day(_ interval: DateInterval) -> NSPredicate {
        HKQuery.predicateForSamples(withStart: interval.start, end: interval.end, options: .strictStartDate)
    }

    private func statistic(_ id: HKQuantityTypeIdentifier, _ options: HKStatisticsOptions, _ unit: HKUnit, _ interval: DateInterval) async throws -> Int? {
        let query = HKStatisticsQueryDescriptor(predicate: .quantitySample(type: HKQuantityType(id), predicate: day(interval)), options: options)
        do {
            let result = try await query.result(for: store)
            let quantity = options == .cumulativeSum ? result?.sumQuantity() : result?.averageQuantity()
            return quantity.map { Int($0.doubleValue(for: unit).rounded()) }
        } catch let error as HKError where error.code == .errorNoData {
            return nil
        }
    }

    private func sleepMinutes(in window: DateInterval) async throws -> Int? {
        let predicate = NSCompoundPredicate(andPredicateWithSubpredicates: [
            HKQuery.predicateForSamples(withStart: window.start, end: window.end),
            HKCategoryValueSleepAnalysis.predicateForSamples(equalTo: HKCategoryValueSleepAnalysis.allAsleepValues),
        ])
        let query = HKSampleQueryDescriptor(predicates: [.categorySample(type: sleep, predicate: predicate)], sortDescriptors: [])
        let parts = try await query.result(for: store).compactMap { DateInterval(start: $0.startDate, end: $0.endDate).intersection(with: window) }
        return parts.isEmpty ? nil : SectionRenderer.mergedMinutes(parts)
    }
}
