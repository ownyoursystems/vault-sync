#if os(macOS)
import Foundation
import Testing
@testable import VaultLink

@Suite struct IdentityTests {
    private struct Unusable: Error {}

    @Test func aCertificateThatCannotBeImportedIsMadeAgain() throws {
        var made = 0
        try MacIdentity.firstUsable(make: { made += 1 }, check: { if made < 3 { throw Unusable() } })
        #expect(made == 3)
    }

    @Test func givesUpAfterTheLastAttempt() {
        var made = 0
        #expect(throws: Unusable.self) {
            try MacIdentity.firstUsable(attempts: 4, make: { made += 1 }, check: { throw Unusable() })
        }
        #expect(made == 4)
    }
}
#endif
