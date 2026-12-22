import CryptoKit
import Foundation
import Network
import Testing
@testable import VaultLink

private func manifest(_ files: [String: String], skipped: Set<String> = []) -> Manifest {
    Manifest(identity: "x", files: files.mapValues { FileInfo(hash: $0, size: 1, modified: 1) }, skipped: skipped)
}

@Suite struct PlannerTests {
    private func action(_ l: String?, _ r: String?, _ b: String?) -> LinkAction? {
        LinkPlanner.plan(local: manifest(l.map { ["a.md": $0] } ?? [:]), remote: manifest(r.map { ["a.md": $0] } ?? [:]),
                         base: b.map { ["a.md": $0] } ?? [:]).actions["a.md"]
    }

    @Test func everyCase() {
        #expect(action("1", nil, nil) == .send)
        #expect(action(nil, "1", nil) == .fetch)
        #expect(action("1", "1", nil) == nil)
        #expect(action("1", "2", nil) == .keepBoth)
        #expect(action("2", "1", "1") == .send)
        #expect(action("1", "2", "1") == .fetch)
        #expect(action("2", "3", "1") == .keepBoth)
        #expect(action(nil, "1", "1") == .trashRemote)
        #expect(action("1", nil, "1") == .trashLocal)
        #expect(action(nil, "2", "1") == .fetch)
        #expect(action("2", nil, "1") == .send)
        #expect(action("2", "2", "1") == nil)
        #expect(action(nil, nil, "1") == nil)
    }

    @Test func caseClashesAndSkippedFilesStayUntouched() {
        let plan = LinkPlanner.plan(local: manifest(["A/x.md": "1", "big.pdf": "1"]), remote: manifest(["a/y.md": "2"], skipped: ["big.pdf"]), base: ["big.pdf": "1"])
        #expect(plan.actions.isEmpty)
        #expect(plan.skipped == ["A/x.md", "a/y.md", "big.pdf"])
    }

    @Test func aSymlinkedFolderPlansNoRemovals() {
        let base = ["d/a.md": "1", "d/sub/b.md": "2"]
        let plan = LinkPlanner.plan(local: manifest([:], skipped: ["d"]), remote: manifest(base), base: base)
        #expect(plan.actions.isEmpty && plan.removals == 0)
        #expect(plan.skipped == ["d", "d/a.md", "d/sub/b.md"])
    }

    @Test func manyRemovalsNeedConfirmation() {
        let base = Dictionary(uniqueKeysWithValues: (0..<100).map { ("\($0).md", "1") })
        let wiped = LinkPlanner.plan(local: manifest([:]), remote: manifest(base), base: base)
        #expect(wiped.removals == 100 && wiped.needsConfirmation(baseCount: 100))
        #expect(LinkPlanner.plan(local: manifest([:]), remote: manifest(["a": "1"]), base: ["a": "1"]).needsConfirmation(baseCount: 1))
        var one = base
        one["1.md"] = nil
        #expect(!LinkPlanner.plan(local: manifest(one), remote: manifest(base), base: base).needsConfirmation(baseCount: 100))
    }

    @Test func conflictNames() {
        #expect(LinkPlanner.conflictName("a.b/c.d.md", stamp: "S") == "a.b/c.d (iPhone conflict S).md")
        #expect(LinkPlanner.conflictName("a.b/c", stamp: "S") == "a.b/c (iPhone conflict S)")
    }
}

private func folder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appending(path: "vault-link-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

@Suite struct StoreTests {
    @Test func refusesEscapesAndHiddenPaths() async throws {
        let root = try folder(), outside = try folder()
        defer { for url in [root, outside] { try? FileManager.default.removeItem(at: url) } }
        try FileManager.default.createSymbolicLink(at: root.appending(path: "link"), withDestinationURL: outside)
        let store = try FileStore(root: root)
        for bad in ["../a.md", "/etc/x", "a/../b", ".git/config", "a/.hidden", "", "a//b", "a\\b", "a\u{0}b", "link/a.md", "link"] {
            await #expect(throws: (any Error).self, "\(bad)") { try await store.write(bad, data: Data("x".utf8), modified: 1, expected: nil) }
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: outside.path).isEmpty)
    }

    @Test func symlinksAreListedAsSkipped() async throws {
        let root = try folder(), outside = try folder()
        defer { for url in [root, outside] { try? FileManager.default.removeItem(at: url) } }
        let store = try FileStore(root: root)
        _ = try await store.createIdentity()
        try FileManager.default.createSymbolicLink(at: root.appending(path: "d"), withDestinationURL: outside)
        let manifest = try await store.manifest()
        #expect(manifest.skipped == ["d"] && manifest.files.isEmpty)
    }

    @Test func refusesInvisibleCharactersInNames() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FileStore(root: root)
        for bad in ["\u{200C}.git/config", "a\u{200B}b.md", "a\u{2060}.md", "\u{FEFF}a.md", "a\u{00AD}.md", "a\u{200F}/b.md"] {
            await #expect(throws: StoreError.badPath, "\(bad.unicodeScalars.map(\.value))") { try await store.write(bad, data: Data("x".utf8), modified: 1, expected: nil) }
        }
        try await store.write("normal \u{00E9}.md", data: Data("x".utf8), modified: 1, expected: nil)
    }

    @Test func writesOnlyOverTheExpectedContentAndKeepsTheOldOne() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FileStore(root: root)
        try await store.write("d/a.md", data: Data("one".utf8), modified: 1000, expected: nil)
        await #expect(throws: StoreError.changed) { try await store.write("d/a.md", data: Data("two".utf8), modified: 1, expected: nil) }
        await #expect(throws: StoreError.changed) { try await store.write("d/a.md", data: Data("two".utf8), modified: 1, expected: FileStore.hash(Data("other".utf8))) }
        #expect(try await store.read("d/a.md").modified == 1000)
        try await store.write("d/a.md", data: Data("two".utf8), modified: 2000, expected: FileStore.hash(Data("one".utf8)))
        try await store.trash("d/a.md", expected: FileStore.hash(Data("two".utf8)))
        let trash = root.appending(path: ".vault-link-trash")
        let kept = FileManager.default.enumerator(at: trash, includingPropertiesForKeys: nil)!.compactMap { try? String(contentsOf: $0 as! URL, encoding: .utf8) }
        #expect(Set(kept) == ["one", "two"])
        await store.pruneTrash(now: .now + 40 * 86400)
        #expect(try FileManager.default.contentsOfDirectory(atPath: trash.path).isEmpty)
    }

    @Test func anEditAtTheWorstMomentSurvives() async throws {
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = try FileStore(root: root), file = root.appending(path: "a.md"), one = Data("one".utf8)
        try await store.write("a.md", data: one, modified: 1, expected: nil)
        await store.setBeforeChange { try? Data("typed now".utf8).write(to: file) }
        await #expect(throws: StoreError.changed) { try await store.write("a.md", data: Data("two".utf8), modified: 1, expected: FileStore.hash(one)) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "typed now")
        try one.write(to: file)
        await #expect(throws: StoreError.changed) { try await store.trash("a.md", expected: FileStore.hash(one)) }
        #expect(try String(contentsOf: file, encoding: .utf8) == "typed now")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).filter { $0.hasPrefix(".vault-link-") } == [".vault-link-trash"])
    }

    @Test func iCloudAndMissingIdentityAreRefused() async throws {
        #expect(throws: StoreError.inICloud) { try FileStore(root: URL(filePath: "/tmp/Mobile Documents/x")) }
        let root = try folder()
        defer { try? FileManager.default.removeItem(at: root) }
        await #expect(throws: StoreError.identityMissing) { try await FileStore(root: root).manifest() }
    }
}

#if os(macOS)
final class Pairings: @unchecked Sendable {
    private let lock = NSLock()
    private var keys: [String: Data] = [:]
    init(_ secret: Data) {
        let key = LinkAuth.authKey(secret: secret)
        keys[LinkAuth.keyId(key)] = key
    }
    func key(_ id: String) -> Data? { lock.withLock { keys[id] } }
    func removeAll() { lock.withLock { keys = [:] } }
}

/// Collects every byte a client sends.
private final class Sent: @unchecked Sendable {
    private let lock = NSLock()
    private var packets = Data()
    func add(_ data: Data) { lock.withLock { packets.append(data) } }
    var all: Data { lock.withLock { packets } }
}

private struct Rig {
    let server: LinkServer, port: UInt16, identity: MacIdentity, pairings: Pairings, secret: Data
    let cleanup: [URL]

    static func make() async throws -> Rig {
        let mac = try folder(), keys = try folder()
        let store = try FileStore(root: mac)
        _ = try await store.createIdentity()
        let identity = try MacIdentity.load(in: keys)
        let secret = try LinkAuth.random(), pairings = Pairings(secret)
        let server = LinkServer(stores: ["test": store], identity: try identity.identity(), pin: identity.pin) { pairings.key($0) }
        return Rig(server: server, port: try await server.start(port: 0, loopbackOnly: true), identity: identity, pairings: pairings, secret: secret, cleanup: [mac, keys])
    }

    var code: PairingCode { PairingCode(hosts: ["127.0.0.1"], port: port, pin: identity.pin, secret: secret) }

    func finish() async {
        await server.stop()
        for url in cleanup { try? FileManager.default.removeItem(at: url) }
    }

    /// Runs the handshake by hand. Returns the server nonce, the answer to the hello and the answer to the proof.
    func handshake(version: Int? = LinkAuth.version, secret: Data? = nil, pin: Data? = nil, keyId: String? = nil, clientNonce: Data? = nil,
                   proof: Data? = nil) async throws -> (serverNonce: Data?, hello: Response, answer: Response?, proof: Data?) {
        let channel = Channel(NWConnection(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!, using: Channel.clientParameters(pin: identity.pin)))
        defer { channel.close() }
        try await channel.start(timeout: 5)
        let key = LinkAuth.authKey(secret: secret ?? self.secret), id = keyId ?? LinkAuth.keyId(key), nonce = try clientNonce ?? LinkAuth.random()
        try await channel.send(Request(.hello, version: version, keyId: id), body: nonce)
        let (hello, serverNonce) = try await channel.receive(Response.self, maxBody: 64)
        guard hello.error == nil else { return (nil, hello, nil, nil) }
        let sent = proof ?? LinkAuth.proof(authKey: key, keyId: id, clientNonce: nonce, serverNonce: serverNonce, pin: pin ?? identity.pin)
        try await channel.send(Request(.proof), body: sent)
        let (answer, _) = try await channel.receive(Response.self, maxBody: 64)
        return (serverNonce, hello, answer, sent)
    }
}

@Suite(.serialized) struct AccessTests {
    @Test func aCorrectProofAuthorizes() async throws {
        let rig = try await Rig.make()
        let client = try await LinkClient.connect(rig.code)
        #expect(try await client.vaults() == ["test"])
        let raw = try await rig.handshake()
        #expect(raw.serverNonce?.count == 32 && raw.answer?.error == nil)
        await client.close()
        await rig.finish()
    }

    @Test func aWrongSecretFails() async throws {
        let rig = try await Rig.make()
        var wrong = rig.code
        wrong.secret = Data(repeating: 9, count: 32)
        await #expect(throws: LinkError.self) { try await LinkClient.connect(wrong) }
        #expect(try await rig.handshake(secret: Data(repeating: 9, count: 32)).answer?.error == "refused")
        await rig.finish()
    }

    @Test func aReplayedProofFailsAgainstANewServerNonce() async throws {
        let rig = try await Rig.make()
        let nonce = try LinkAuth.random()
        let first = try await rig.handshake(clientNonce: nonce)
        #expect(first.answer?.error == nil)
        let replay = try await rig.handshake(clientNonce: nonce, proof: first.proof)
        #expect(replay.serverNonce != first.serverNonce)
        #expect(replay.answer?.error == "refused")
        await rig.finish()
    }

    @Test func anUnknownKeyIdFailsOnlyAtTheProof() async throws {
        let rig = try await Rig.make()
        let result = try await rig.handshake(keyId: String(repeating: "ab", count: 16))
        #expect(result.hello.error == nil && result.serverNonce?.count == 32)
        #expect(result.answer?.error == "refused")
        await rig.finish()
    }

    @Test func aProofForAnotherPinFails() async throws {
        let rig = try await Rig.make()
        #expect(try await rig.handshake(pin: Data(repeating: 1, count: 32)).answer?.error == "refused")
        await rig.finish()
    }

    @Test func aVersionOneHelloIsRefusedWithAClearError() async throws {
        let rig = try await Rig.make()
        let result = try await rig.handshake(version: nil)
        #expect(result.hello.error?.contains("Pair again") == true && result.answer == nil)
        await rig.finish()
    }

    @Test func anOldPairingCodeIsRefused() {
        do {
            _ = try PairingCode(text: "vaultlink1:e30=")
            Issue.record("accepted")
        } catch LinkError.oldCode {}
        catch { Issue.record("wrong error \(error)") }
    }

    @Test func unpairEndsARunningSession() async throws {
        let rig = try await Rig.make()
        let client = try await LinkClient.connect(rig.code)
        #expect(try await client.vaults() == ["test"])
        rig.pairings.removeAll()
        await #expect(throws: (any Error).self) { try await client.vaults() }
        await client.close()
        await rig.finish()
    }

    @Test func theSecretAndTheAuthKeyNeverLeaveTheClient() async throws {
        let rig = try await Rig.make()
        let sent = Sent()
        let client = try await LinkClient.connect(rig.code, tap: { sent.add($0) })
        _ = try await client.vaults()
        let key = LinkAuth.authKey(secret: rig.secret)
        let bytes = sent.all
        #expect(bytes.count > 100)
        for secret in [rig.secret, key] {
            for form in [secret, Data(secret.base64EncodedString().utf8), Data(secret.map { String(format: "%02x", $0) }.joined().utf8)] {
                #expect(bytes.range(of: form) == nil)
            }
        }
        await client.close()
        await rig.finish()
    }

    @Test func identityFilesAreTightenedEvenWhenTheyExisted() throws {
        let keys = try folder()
        defer { try? FileManager.default.removeItem(at: keys) }
        _ = try MacIdentity.load(in: keys)
        let config = keys.appending(path: "config.json")
        try Data("{}".utf8).write(to: config)
        let names = ["identity.p12", "identity.pass", "config.json"]
        for name in names { try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: keys.appending(path: name).path) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: keys.path)
        _ = try MacIdentity.load(in: keys)
        func mode(_ url: URL) throws -> Int { try (FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int ?? 0) & 0o777 }
        #expect(try mode(keys) == 0o700)
        for name in names { #expect(try mode(keys.appending(path: name)) == 0o600, "\(name)") }
    }
}

@Suite(.serialized) struct EndToEndTests {
    @Test func encryptedSyncBothWays() async throws {
        let mac = try folder(), phone = try folder(), keys = try folder()
        defer { for url in [mac, phone, keys] { try? FileManager.default.removeItem(at: url) } }
        func put(_ root: URL, _ path: String, _ text: String) throws {
            let url = root.appending(path: path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        func get(_ root: URL, _ path: String) -> String? { try? String(contentsOf: root.appending(path: path), encoding: .utf8) }

        let macStore = try FileStore(root: mac), phoneStore = try FileStore(root: phone)
        var state = LinkState(localIdentity: try await phoneStore.createIdentity(), remoteIdentity: try await macStore.createIdentity())
        let identity = try MacIdentity.load(in: keys)
        let secret = Data(repeating: 7, count: 32), pairings = Pairings(secret)
        let server = LinkServer(stores: ["test": macStore], identity: try identity.identity(), pin: identity.pin) { pairings.key($0) }
        let port = try await server.start(port: 0, loopbackOnly: true)
        let code = try PairingCode(text: PairingCode(hosts: ["127.0.0.1"], port: port, pin: identity.pin, secret: secret).text)

        var wrongSecret = code, wrongPin = code
        wrongSecret.secret = Data(repeating: 8, count: 32)
        wrongPin.pin = Data(repeating: 0, count: 32)
        await #expect(throws: LinkError.self) { try await LinkClient.connect(wrongSecret) }
        await #expect(throws: LinkError.self) { try await LinkClient.connect(wrongPin) }

        let client = try await LinkClient.connect(code)
        #expect(try await client.vaults() == ["test"])
        try put(mac, "Заметки/й é.md", "from mac")
        try put(mac, ".obsidian/app.json", "{}")
        try put(phone, "b.md", "from phone")
        try put(phone, "big.bin", String(repeating: "x", count: 3_000_000))
        try put(mac, "both.md", "mac text")
        try put(phone, "both.md", "phone text")
        func sync(_ allow: Bool = false) async throws -> LinkReport {
            try await client.sync("test", store: phoneStore, state: &state, allowRemovals: allow, stamp: "S") { _ in }
        }
        let first = try await sync()
        #expect(first == LinkReport(sent: 2, fetched: 1, trashed: 0, conflicts: 1))
        #expect(get(phone, "Заметки/й é.md") == "from mac" && get(mac, "b.md") == "from phone")
        #expect(get(phone, ".obsidian/app.json") == nil)
        for root in [mac, phone] {
            #expect(get(root, "both.md") == "mac text")
            #expect(get(root, "both (iPhone conflict S).md") == "phone text")
        }
        #expect(try await sync() == LinkReport())

        try put(phone, "b.md", "edited on phone")
        try FileManager.default.removeItem(at: mac.appending(path: "big.bin"))
        #expect(try await sync() == LinkReport(sent: 1, trashed: 1))
        #expect(get(mac, "b.md") == "edited on phone" && get(phone, "big.bin") == nil)

        for name in try FileManager.default.contentsOfDirectory(atPath: phone.path) where !name.hasPrefix(".") {
            try FileManager.default.removeItem(at: phone.appending(path: name))
        }
        await #expect(throws: LinkError.self) { try await sync() }
        #expect(get(mac, "b.md") == "edited on phone")

        try FileManager.default.removeItem(at: phone.appending(path: ".vault-link-id"))
        await #expect(throws: StoreError.identityMissing) { try await sync(true) }
        await client.close()
        await server.stop()
    }
}
#endif

#if os(macOS)
@Suite struct BindTests {
    @Test func bindsOneAddressOnAFixedPort() async throws {
        let keys = try folder(), mac = try folder()
        defer { for url in [keys, mac] { try? FileManager.default.removeItem(at: url) } }
        let store = try FileStore(root: mac)
        _ = try await store.createIdentity()
        let identity = try MacIdentity.load(in: keys)
        let probe = LinkServer(stores: ["test": store], identity: try identity.identity(), pin: identity.pin) { _ in nil }
        let free = try await probe.start(port: 0, loopbackOnly: true)
        await probe.stop()
        try await Task.sleep(for: .milliseconds(200))
        let server = LinkServer(stores: ["test": store], identity: try identity.identity(), pin: identity.pin) { _ in nil }
        #expect(try await server.start(port: free, address: "127.0.0.1") == free)
        await server.stop()
    }
}
#endif
