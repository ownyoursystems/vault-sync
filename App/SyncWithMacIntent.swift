import AppIntents
import UIKit
import VaultLink

struct SyncWithMacIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync with Mac"
    static let description = IntentDescription("Runs the Mac link sync for every linked vault. Removals that need confirmation are held for the app.")
    static let openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        // The pairing and the link files are readable only while the phone is unlocked.
        guard UIApplication.shared.isProtectedDataAvailable else { return .result(dialog: "Not synced. Unlock the iPhone and run it again.") }
        do {
            let results = try await LinkEngine().syncEach()
            return .result(dialog: "\(LinkSummary.dialog(results))")
        } catch {
            return .result(dialog: "Not synced. \(error.localizedDescription)")
        }
    }
}
