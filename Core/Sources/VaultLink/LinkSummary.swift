import Foundation

/// The result of one vault in a sync started without the app in front, for example from Shortcuts.
public enum LinkOutcome: Equatable, Sendable {
    case synced(LinkReport)
    /// Removals that need confirmation in the app. Nothing was changed.
    case held(Int)
    case failed(String)

    public init(_ error: Error) {
        if case LinkError.needsConfirmation(let count) = error { self = .held(count) } else { self = .failed(error.localizedDescription) }
    }
}

public enum LinkSummary {
    /// One short line per vault, for a Shortcuts dialog.
    public static func dialog(_ results: [(vault: String, outcome: LinkOutcome)]) -> String {
        guard !results.isEmpty else { return "No vault is linked. Link one in the app first." }
        return results.map { vault, outcome in
            switch outcome {
            case .synced(let r):
                let counts = r.sent + r.fetched + r.trashed + r.conflicts == 0
                    ? "Already equal."
                    : "Sent \(r.sent), received \(r.fetched), moved to trash \(r.trashed), conflict copies \(r.conflicts)."
                let issues = r.problems.count + r.skipped.count
                return "\(vault): \(counts)" + (issues == 0 ? "" : " \(issues) files need a look in the app.")
            case .held(let count):
                return "\(vault): not synced. \(count) files would be moved to the trash folder. Confirm this in the app."
            case .failed(let reason):
                return "\(vault): not synced. \(reason)"
            }
        }.joined(separator: "\n")
    }
}
