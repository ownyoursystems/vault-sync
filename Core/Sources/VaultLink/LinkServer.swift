import CryptoKit
import Foundation
import Network
import Security

/// Runs on the Mac. Serves only to phones whose token hash is known.
public actor LinkServer {
    private let stores: [String: FileStore]
    private let pin: Data
    /// The auth key of a paired phone, or nil when the key id is not paired.
    private let authKey: @Sendable (String) -> Data?
    private let identity: SecIdentity
    private var listener: NWListener?
    private var open = 0

    public init(stores: [String: FileStore], identity: SecIdentity, pin: Data, authKey: @escaping @Sendable (String) -> Data?) {
        (self.stores, self.identity, self.pin, self.authKey) = (stores, identity, pin, authKey)
    }

    /// Returns the port in use. Pass 0 for any free port. `loopbackOnly` binds 127.0.0.1, so no other device can connect.
    /// `address` binds the listener to one local address, for example a VPN address, instead of all interfaces.
    public func start(port: UInt16, loopbackOnly: Bool = false, address: String? = nil) async throws -> UInt16 {
        let parameters = Channel.serverParameters(identity: identity)
        if let host = loopbackOnly ? "127.0.0.1" : address {
            parameters.requiredLocalEndpoint = .hostPort(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .any)
        }
        // With a required local endpoint the port is part of it; naming it twice is refused by Network.
        let listener = parameters.requiredLocalEndpoint == nil
            ? try NWListener(using: parameters, on: NWEndpoint.Port(rawValue: port) ?? .any)
            : try NWListener(using: parameters)
        listener.newConnectionHandler = { connection in Task { await self.accept(connection) } }
        self.listener = listener
        for await state in AsyncStream<NWListener.State>(bufferingPolicy: .unbounded, { stream in
            listener.stateUpdateHandler = { stream.yield($0) }
            listener.start(queue: Channel.queue)
        }) {
            if case .ready = state { return listener.port!.rawValue }
            if case .failed(let error) = state { throw error }
        }
        throw LinkError.noConnection
    }

    public func stop() { listener?.cancel() }

    private func accept(_ connection: NWConnection) async {
        guard open < 8 else { connection.cancel(); return }
        open += 1
        defer { open -= 1 }
        let channel = Channel(connection)
        defer { channel.close() }
        do {
            try await channel.start(timeout: 10)
            let (hello, clientNonce) = try await Channel.within(10, cancel: { channel.close() }) { try await channel.receive(Request.self, maxBody: 64) }
            guard hello.operation == .hello, hello.version == LinkAuth.version else {
                try await channel.send(Response(error: LinkAuth.oldVersionText))
                return
            }
            // An unknown key id gets a nonce too and fails only at the proof, so key ids cannot be probed.
            let keyId = hello.keyId ?? ""
            let serverNonce = try LinkAuth.random()
            try await channel.send(Response(), body: serverNonce)
            let (step, proof) = try await Channel.within(10, cancel: { channel.close() }) { try await channel.receive(Request.self, maxBody: 64) }
            let key = authKey(keyId)
            let used = try key ?? LinkAuth.random()
            let valid = LinkAuth.verify(proof, authKey: used, keyId: keyId, clientNonce: clientNonce, serverNonce: serverNonce, pin: pin)
            guard step.operation == .proof, clientNonce.count == 32, key != nil, valid else {
                try await Task.sleep(for: .seconds(1))
                try await channel.send(Response(error: "refused"))
                return
            }
            try await channel.send(Response())
            while true {
                let (request, body) = try await Channel.within(120, cancel: { channel.close() }) {
                    try await channel.receive(Request.self, maxBody: FileStore.maxFileSize)
                }
                // An unpair made meanwhile ends the session at its next request.
                guard authKey(keyId) != nil else { return }
                do {
                    let (response, data) = try await answer(request, body)
                    try await channel.send(response, body: data)
                } catch let error as StoreError {
                    try await channel.send(Response(error: error.rawValue))
                }
            }
        } catch {
            // The phone closed the connection or broke the protocol. Nothing to answer.
        }
    }

    private func answer(_ request: Request, _ body: Data) async throws -> (Response, Data) {
        if request.operation == .vaults { return (Response(), try JSONEncoder().encode(stores.keys.sorted())) }
        guard let store = request.vault.flatMap({ stores[$0] }) else { throw StoreError.missing }
        if request.operation == .manifest {
            do { return (Response(), try JSONEncoder().encode(try await store.manifest())) }
            catch let error as StoreError { throw error }
            catch { throw StoreError.unreadableFolder }
        }
        guard let path = request.path else { throw StoreError.badPath }
        do {
            switch request.operation {
            case .read:
                let file = try await store.read(path)
                return (Response(modified: file.modified), file.data)
            case .write:
                try await store.write(path, data: body, modified: request.modified ?? Date.now.timeIntervalSince1970, expected: request.expected)
            case .trash:
                guard let expected = request.expected else { throw StoreError.changed }
                try await store.trash(path, expected: expected)
            case .hello, .proof, .vaults, .manifest: throw StoreError.badPath
            }
        } catch let error as StoreError { throw error } catch { throw StoreError.unreadableFolder }
        return (Response(), Data())
    }
}
