import Testing
@testable import VaultLink

@Suite struct SummaryTests {
    @Test func noVault() {
        #expect(LinkSummary.dialog([]) == "No vault is linked. Link one in the app first.")
    }

    @Test func counts() {
        var report = LinkReport()
        (report.sent, report.fetched, report.trashed, report.conflicts) = (2, 3, 1, 0)
        report.skipped = ["big.pdf"]
        #expect(LinkSummary.dialog([("notes", .synced(report))])
            == "notes: Sent 2, received 3, moved to trash 1, conflict copies 0. 1 files need a look in the app.")
        #expect(LinkSummary.dialog([("notes", .synced(LinkReport()))]) == "notes: Already equal.")
    }

    @Test func removalsStayHeld() {
        #expect(LinkOutcome(LinkError.needsConfirmation(12)) == .held(12))
        #expect(LinkSummary.dialog([("notes", .held(12))]).contains("12 files would be moved to the trash folder. Confirm this in the app."))
    }

    @Test func failureNamesTheReason() {
        let outcome = LinkOutcome(LinkError.noConnection)
        #expect(outcome == .failed(LinkError.noConnection.localizedDescription))
        #expect(LinkSummary.dialog([("a", outcome), ("b", .synced(LinkReport()))]).split(separator: "\n").count == 2)
    }
}
