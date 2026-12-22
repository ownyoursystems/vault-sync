import Foundation
import VaultSyncCore

struct Settings: Codable, Equatable {
    var bookmark: Data?
    var healthToNote = false
    var calendar = false
    var showEventTitles = false
    var reminders = false
    var weight = false
    var weightKey = "weight"
    var unit = WeightUnit.kg
    var days = 7
    var automatic = false
    var confirmedHealthWrite = false
    /// The version of the privacy text the person agreed to. Nil until they agree.
    var privacyVersion: Int?

    var hasAgreed: Bool { privacyVersion == PrivacyText.version }
}

struct StoredState: Codable, Equatable {
    var settings = Settings()
    var weights: [String: WeightBase] = [:]
}

/// One protected file. An unreadable file stops the app from syncing instead of looking like a fresh start.
struct StateStore {
    private let url: URL

    init(url: URL = URL.applicationSupportDirectory.appending(path: "state.json")) { self.url = url }

    func load() throws -> StoredState {
        guard FileManager.default.fileExists(atPath: url.path) else { return StoredState() }
        return try JSONDecoder().decode(StoredState.self, from: Data(contentsOf: url))
    }

    func save(_ state: StoredState) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(state).write(to: url, options: [.atomic, .completeFileProtection])
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = url
        try target.setResourceValues(values)
    }
}
