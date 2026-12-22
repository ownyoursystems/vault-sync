import Foundation
import Network

/// What the phone remembers about one linked vault.
public struct LinkState: Codable, Equatable, Sendable {
    public var localIdentity: String
    public var remoteIdentity: String
    public var base: [String: String] = [:]
    public var cache: [String: FileInfo] = [:]
    public init(localIdentity: String, remoteIdentity: String) { (self.localIdentity, self.remoteIdentity) = (localIdentity, remoteIdentity) }
}

public struct LinkReport: Equatable, Sendable {
    public var sent = 0, fetched = 0, trashed = 0, conflicts = 0
    public var skipped: [String] = []
    public var problems: [String] = []
}

public actor LinkClient {
    private let channel: Channel
    private init(_ channel: Channel) { self.channel = channel }

    public static func connect(_ code: PairingCode) async throws -> LinkClient { try await connect(code, tap: nil) }

    static func connect(_ code: PairingCode, tap: (@Sendable (Data) -> Void)?) async throws -> LinkClient {
        let key = LinkAuth.authKey(secret: code.secret), keyId = LinkAuth.keyId(key)
        var last: Error = LinkError.noConnection
        for host in code.hosts {
            let channel = Channel(NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: code.port)!, using: Channel.clientParameters(pin: code.pin)), tap: tap)
            do {
                try await channel.start(timeout: 5)
                let client = LinkClient(channel)
                let clientNonce = try LinkAuth.random()
                let serverNonce = try await client.call(Request(.hello, version: LinkAuth.version, keyId: keyId), body: clientNonce).1
                guard serverNonce.count == 32 else { throw LinkError.protocolError }
                let proof = LinkAuth.proof(authKey: key, keyId: keyId, clientNonce: clientNonce, serverNonce: serverNonce, pin: code.pin)
                do { _ = try await client.call(Request(.proof), body: proof) } catch LinkError.remote { throw LinkError.refused }
                return client
            } catch {
                channel.close()
                last = error
                if case LinkError.refused = error { throw error }
            }
        }
        throw last
    }

    public func close() { channel.close() }

    public func vaults() async throws -> [String] { try JSONDecoder().decode([String].self, from: await call(Request(.vaults)).1) }

    public func manifest(_ vault: String) async throws -> Manifest {
        try JSONDecoder().decode(Manifest.self, from: await call(Request(.manifest, vault: vault)).1)
    }

    private func call(_ request: Request, body: Data = Data()) async throws -> (Response, Data) {
        let channel = channel
        let (response, data) = try await Channel.within(120, cancel: { channel.close() }) {
            try await channel.send(request, body: body)
            return try await channel.receive(Response.self, maxBody: FileStore.maxFileSize)
        }
        if let error = response.error {
            if let known = StoreError(rawValue: error) { throw known }
            throw LinkError.remote(error)
        }
        return (response, data)
    }

    /// `save` runs every 50 files. After an interruption, files that are already equal are simply recorded again.
    public func sync(_ vault: String, store: FileStore, state: inout LinkState, allowRemovals: Bool, stamp: String,
                     progress: @Sendable (_ done: Int, _ total: Int) -> Void = { _, _ in },
                     save: @Sendable (LinkState) throws -> Void) async throws -> LinkReport {
        let local = try await store.manifest(), remote = try await manifest(vault)
        guard local.identity == state.localIdentity, remote.identity == state.remoteIdentity else { throw LinkError.identityChanged }
        state.cache = local.files
        let plan = LinkPlanner.plan(local: local, remote: remote, base: state.base)
        if !allowRemovals, plan.needsConfirmation(baseCount: state.base.count) { throw LinkError.needsConfirmation(plan.removals) }

        var report = LinkReport()
        report.skipped = plan.skipped.sorted()
        for (path, hash) in plan.equal { state.base[path] = hash }
        for path in plan.forgotten { state.base[path] = nil }
        try save(state)

        for (index, (path, action)) in plan.actions.sorted(by: { $0.key < $1.key }).enumerated() {
            progress(index, plan.actions.count)
            let l = local.files[path]?.hash, r = remote.files[path]?.hash
            do {
                switch action {
                case .send:
                    state.base[path] = try await send(path, vault, store, expecting: l!, replacing: r)
                    report.sent += 1
                case .fetch:
                    state.base[path] = try await fetch(path, vault, store, expecting: r!, replacing: l)
                    report.fetched += 1
                case .trashLocal:
                    try await store.trash(path, expected: l!)
                    state.base[path] = nil
                    report.trashed += 1
                case .trashRemote:
                    _ = try await call(Request(.trash, vault: vault, path: path, expected: r!))
                    state.base[path] = nil
                    report.trashed += 1
                case .keepBoth:
                    let copy = LinkPlanner.conflictName(path, stamp: stamp)
                    let mine = try await store.read(path)
                    guard FileStore.hash(mine.data) == l else { throw StoreError.changed }
                    try await store.write(copy, data: mine.data, modified: mine.modified, expected: nil)
                    state.base[copy] = try await send(copy, vault, store, expecting: l!, replacing: nil)
                    state.base[path] = try await fetch(path, vault, store, expecting: r!, replacing: l)
                    report.conflicts += 1
                }
                if index % 50 == 49 { try save(state) }
            } catch let error as StoreError {
                report.problems.append("\(path): \(error.localizedDescription)")
            }
        }
        try save(state)
        await store.pruneTrash()
        return report
    }

    private func send(_ path: String, _ vault: String, _ store: FileStore, expecting: String, replacing: String?) async throws -> String {
        let file = try await store.read(path)
        guard FileStore.hash(file.data) == expecting else { throw StoreError.changed }
        _ = try await call(Request(.write, vault: vault, path: path, expected: replacing, modified: file.modified), body: file.data)
        return expecting
    }

    private func fetch(_ path: String, _ vault: String, _ store: FileStore, expecting: String, replacing: String?) async throws -> String {
        let (response, data) = try await call(Request(.read, vault: vault, path: path))
        guard FileStore.hash(data) == expecting else { throw StoreError.changed }
        try await store.write(path, data: data, modified: response.modified ?? Date.now.timeIntervalSince1970, expected: replacing)
        return expecting
    }
}
