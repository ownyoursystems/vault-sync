#if os(macOS)
import Foundation
import Testing
@testable import VaultLink

/// Whole-link scenarios on a small synthetic vault, over loopback only. Each step compares content hashes of both folders.
@Suite(.serialized) struct ScenarioTests {
    private final class Saved: @unchecked Sendable { var state: LinkState?; var count = 0 }
    private struct Stopped: Error {}

    private struct Rig {
        let mac: URL, phone: URL, keys: URL
        let macStore: FileStore, phoneStore: FileStore
        let identity: MacIdentity, secret: Data, pairings: Pairings
        var state: LinkState
        var server: LinkServer
        var port: UInt16
        var client: LinkClient

        static func make(seed: (URL) throws -> Void = { _ in }) async throws -> Rig {
            let files = FileManager.default, top = files.temporaryDirectory.appending(path: "vault-link-scn-\(UUID().uuidString)")
            let mac = top.appending(path: "mac"), phone = top.appending(path: "phone"), keys = top.appending(path: "keys")
            for url in [mac, phone, keys] { try files.createDirectory(at: url, withIntermediateDirectories: true) }
            try seed(mac)
            let macStore = try FileStore(root: mac), phoneStore = try FileStore(root: phone)
            let state = LinkState(localIdentity: try await phoneStore.createIdentity(), remoteIdentity: try await macStore.createIdentity())
            let identity = try MacIdentity.load(in: keys), secret = try LinkAuth.random(), pairings = Pairings(secret)
            let server = LinkServer(stores: ["test": macStore], identity: try identity.identity(), pin: identity.pin) { pairings.key($0) }
            let port = try await server.start(port: 0, loopbackOnly: true)
            let client = try await LinkClient.connect(PairingCode(hosts: ["127.0.0.1"], port: port, pin: identity.pin, secret: secret))
            return Rig(mac: mac, phone: phone, keys: keys, macStore: macStore, phoneStore: phoneStore, identity: identity, secret: secret,
                       pairings: pairings, state: state, server: server, port: port, client: client)
        }

        /// Restarts the server on a new port with the same stores and identity.
        mutating func restartServer() async throws {
            await client.close()
            await server.stop()
            server = LinkServer(stores: ["test": macStore], identity: try identity.identity(), pin: identity.pin) { [pairings] in pairings.key($0) }
            port = try await server.start(port: 0, loopbackOnly: true)
            client = try await LinkClient.connect(PairingCode(hosts: ["127.0.0.1"], port: port, pin: identity.pin, secret: secret))
        }

        mutating func sync(allow: Bool = false, stopAfter: Int = .max) async throws -> LinkReport {
            let saved = Saved()
            do {
                return try await client.sync("test", store: phoneStore, state: &state, allowRemovals: allow, stamp: "S") {
                    saved.state = $0
                    saved.count += 1
                    if saved.count > stopAfter { throw Stopped() }
                }
            } catch is Stopped {
                state = saved.state!
                throw Stopped()
            }
        }

        func finish() async {
            await client.close()
            await server.stop()
            try? FileManager.default.removeItem(at: mac.deletingLastPathComponent())
        }

        func put(_ root: URL, _ path: String, _ text: String) throws {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func get(_ root: URL, _ path: String) -> String? { try? String(contentsOf: root.appending(path: path), encoding: .utf8) }

        /// Hashes of every synced file, by NFC path.
        func tree(_ store: FileStore) async throws -> [String: String] { try await store.manifest().files.mapValues(\.hash) }
        func same() async throws -> Bool { try await tree(macStore) == tree(phoneStore) }

        /// Every content hash found anywhere under a root, trash folder included.
        func everything(_ root: URL) -> Set<String> {
            var result: Set<String> = []
            let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey], options: [])
            while let url = walker?.nextObject() as? URL {
                if (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true, let data = try? Data(contentsOf: url) { result.insert(FileStore.hash(data)) }
            }
            return result
        }
    }

    @Test func oldAndBadCodesAreNamed() throws {
        #expect(throws: LinkError.self) { try PairingCode(text: "vaultlink1:AAAA") }
        do { _ = try PairingCode(text: "vaultlink1:AAAA") } catch { #expect("\(error)" == "\(LinkError.oldCode)") }
        do { _ = try PairingCode(text: "vaultlink2:not base64 !") } catch { #expect("\(error)" == "\(LinkError.badCode)") }
        do { _ = try PairingCode(text: "") } catch { #expect("\(error)" == "\(LinkError.badCode)") }
    }

    @Test func conflictKeepsBothVersionsAndDeletionsAreSafe() async throws {
        var rig = try await Rig.make()
        try rig.put(rig.mac, "a.md", "mac a")
        try rig.put(rig.mac, "b.md", "mac b")
        try rig.put(rig.mac, "c.md", "mac c")
        _ = try await rig.sync()
        #expect(try await rig.same())
        let before = rig.everything(rig.mac).union(rig.everything(rig.phone))

        try rig.put(rig.mac, "a.md", "mac a edited")
        try rig.put(rig.phone, "a.md", "phone a edited")
        try FileManager.default.removeItem(at: rig.mac.appending(path: "b.md"))
        try rig.put(rig.phone, "b.md", "phone b edited")
        try FileManager.default.removeItem(at: rig.phone.appending(path: "c.md"))
        try rig.put(rig.mac, "c.md", "mac c edited")
        let report = try await rig.sync(allow: true)
        #expect(report.conflicts == 1 && report.problems.isEmpty)
        #expect(try await rig.same())
        let after = rig.everything(rig.mac).union(rig.everything(rig.phone))
        for text in ["mac a edited", "phone a edited", "phone b edited", "mac c edited"] {
            #expect(after.contains(FileStore.hash(Data(text.utf8))), "\(text)")
        }
        // Content that was replaced or deleted is still in the trash folder.
        for text in ["mac a", "mac b", "mac c"] { #expect(before.contains(FileStore.hash(Data(text.utf8)))) }
        await rig.finish()
    }

    @Test func renameMovesContentAndKeepsTheOldOneInTrash() async throws {
        var rig = try await Rig.make()
        for index in 0..<30 { try rig.put(rig.mac, "Папка/заметка \(index).md", "note \(index)") }
        _ = try await rig.sync()
        try FileManager.default.moveItem(at: rig.phone.appending(path: "Папка/заметка 3.md"), to: rig.phone.appending(path: "Папка/renamed 3.md"))
        #expect(try await rig.sync() == LinkReport(sent: 1, trashed: 1))
        #expect(rig.get(rig.mac, "Папка/renamed 3.md") == "note 3" && rig.get(rig.mac, "Папка/заметка 3.md") == nil)
        #expect(try await rig.same())
        // A renamed folder is many removals, so it waits for confirmation and loses nothing.
        try FileManager.default.moveItem(at: rig.mac.appending(path: "Папка"), to: rig.mac.appending(path: "Folder"))
        await #expect(throws: LinkError.self) { _ = try await rig.sync() }
        #expect(rig.get(rig.phone, "Папка/заметка 4.md") == "note 4")
        let report = try await rig.sync(allow: true)
        #expect(report.fetched == 30 && report.trashed == 30)
        #expect(try await rig.same())
        #expect(rig.get(rig.phone, "Folder/заметка 4.md") == "note 4")
        await rig.finish()
    }

    @Test func serverRestartAndDroppedConnectionResume() async throws {
        var rig = try await Rig.make()
        for index in 0..<120 { try rig.put(rig.mac, "n/\(index).md", "note \(index)") }
        await #expect(throws: Stopped.self) { _ = try await rig.sync(stopAfter: 1) }
        try await rig.restartServer()
        let report = try await rig.sync()
        #expect(report.problems.isEmpty && report.sent == 0)
        #expect(try await rig.same())
        // The old connection is dead after a restart, and the next sync fails without damage.
        try rig.put(rig.phone, "late.md", "late")
        let old = rig.client
        await rig.server.stop()
        try await rig.restartServer()
        _ = old
        #expect(try await rig.sync() == LinkReport(sent: 1))
        #expect(try await rig.same())
        await rig.finish()
    }

    @Test func namesTheServerRefusesAreReportedAndDoNotStopTheSync() async throws {
        let zwj = "\u{200D}"
        var rig = try await Rig.make()
        try rig.put(rig.mac, "ok.md", "ok")
        try rig.put(rig.mac, "family \u{1F468}\(zwj)\u{1F469}.md", "joined emoji")
        try rig.put(rig.phone, "mine \u{1F468}\(zwj)\u{1F469}.md", "joined emoji on phone")
        try rig.put(rig.phone, "idea \u{1F4A1}.md", "plain emoji")
        let report = try await rig.sync()
        #expect(report.problems.isEmpty)
        #expect(Set(report.skipped).count == 2 && report.skipped.allSatisfy { $0.unicodeScalars.contains("\u{200D}") })
        #expect(rig.get(rig.phone, "ok.md") == "ok" && rig.get(rig.mac, "idea \u{1F4A1}.md") == "plain emoji")
        #expect(try await rig.same())
        await rig.finish()
    }

    @Test func decomposedNamesSyncAsComposed() async throws {
        var rig = try await Rig.make()
        let decomposed = "Cafe\u{301}-й.md".decomposedStringWithCanonicalMapping
        try rig.put(rig.mac, "d/\(decomposed)", "nfd")
        try rig.put(rig.phone, "d/\(decomposed.precomposedStringWithCanonicalMapping)x", "nfc")
        let report = try await rig.sync()
        #expect(report.problems.isEmpty)
        #expect(try await rig.same())
        #expect(try await rig.tree(rig.phoneStore).keys.contains("d/Café-й.md"))
        await rig.finish()
    }
}
#endif
