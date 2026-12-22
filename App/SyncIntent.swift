import AppIntents

struct SyncIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync Daily Notes"
    static let description = IntentDescription("Applies clear changes between Apple Health, Calendar, Reminders and your daily notes.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let report = try await SyncEngine().runAutomatically()
        let problems = report.problems.isEmpty ? "" : " \(report.problems.count) need your attention in the app."
        return .result(dialog: "Days updated: \(report.applied).\(problems)")
    }
}
