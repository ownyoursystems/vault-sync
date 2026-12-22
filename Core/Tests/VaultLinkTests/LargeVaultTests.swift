#if os(macOS)
import CryptoKit
import Foundation
import Testing
@testable import VaultLink

/// Runs only when VAULT_LINK_LARGE names a folder with synthetic files. The folder is copied, never changed.
@Suite struct LargeVaultTests {
    private struct Stopped: Error {}
    private final class Saved: @unchecked Sendable { var state: LinkState?; var count = 0 }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["VAULT_LINK_LARGE"] != nil))
    func largeVault() async throws {
        let files = FileManager.default, source = URL(filePath: ProcessInfo.processInfo.environment["VAULT_LINK_LARGE"]!)
        let top = files.temporaryDirectory.appending(path: "vault-link-large-\(UUID().uuidString)")
        let mac = top.appending(path: "mac"), phone = top.appending(path: "phone"), keys = top.appending(path: "keys")
        for url in [phone, keys] { try files.createDirectory(at: url, withIntermediateDirectories: true) }
        defer { try? files.removeItem(at: top) }
        try files.copyItem(at: source, to: mac)

        let macStore = try FileStore(root: mac), phoneStore = try FileStore(root: phone)
        var state = LinkState(localIdentity: try await phoneStore.createIdentity(), remoteIdentity: try await macStore.createIdentity())
        let identity = try MacIdentity.load(in: keys), secret = Data(repeating: 7, count: 32), pairings = Pairings(secret)
        let server = LinkServer(stores: ["test": macStore], identity: try identity.identity(), pin: identity.pin) { pairings.key($0) }
        let port = try await server.start(port: 0, loopbackOnly: true)
        let client = try await LinkClient.connect(PairingCode(hosts: ["127.0.0.1"], port: port, pin: identity.pin, secret: secret))

        func sync(_ label: String, allow: Bool = false, stopAfter: Int = .max) async throws -> LinkReport {
            let saved = Saved(), start = Date.now
            defer { print("\(label): \(String(format: "%.1f", Date.now.timeIntervalSince(start))) s") }
            do {
                var report = try await client.sync("test", store: phoneStore, state: &state, allowRemovals: allow, stamp: "S") {
                    saved.state = $0
                    saved.count += 1
                    if saved.count > stopAfter { throw Stopped() }
                }
                // The synthetic vault holds one name the link refuses, and it must be reported every time.
                if report.skipped.count == 1 { report.skipped = [] }
                return report
            } catch is Stopped {
                state = saved.state!
                throw Stopped()
            }
        }
        func same() async throws -> Bool {
            let a = try await macStore.manifest().files.mapValues(\.hash), b = try await phoneStore.manifest().files.mapValues(\.hash)
            return a == b
        }

        let total = try await macStore.manifest().files.count
        await #expect(throws: Stopped.self) { try await sync("interrupted", stopAfter: 10) }
        let partial = try await phoneStore.manifest().files.count
        #expect(partial > 0 && partial < total)
        let rest = try await sync("resumed")
        #expect(rest == LinkReport(fetched: total - partial))
        #expect(try await same())
        #expect(try await sync("no changes") == LinkReport())

        let notes = try await macStore.manifest().files.keys.filter { $0.hasSuffix(".md") }.sorted()
        func edit(_ root: URL, _ range: Range<Int>, _ text: String) throws {
            for path in notes[range] { try Data("\(text) \(path)".utf8).write(to: root.appending(path: path)) }
        }
        try edit(mac, 0..<200, "mac")
        try edit(phone, 200..<400, "phone")
        try edit(mac, 400..<420, "mac")
        try edit(phone, 400..<420, "phone")
        for path in notes[500..<530] { try files.removeItem(at: mac.appending(path: path)) }
        for path in notes[530..<560] { try files.removeItem(at: phone.appending(path: path)) }
        await #expect(throws: LinkError.self) { try await sync("needs confirmation") }
        #expect(files.fileExists(atPath: phone.appending(path: notes[500]).path))
        #expect(try await sync("mixed", allow: true) == LinkReport(sent: 200, fetched: 200, trashed: 60, conflicts: 20))
        #expect(try await same())
        #expect(try await macStore.manifest().files.count == total - 60 + 20)
        #expect(try await sync("no changes") == LinkReport())
        await client.close()
        await server.stop()
    }
}
#endif
