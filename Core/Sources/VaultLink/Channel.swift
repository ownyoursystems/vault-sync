import CryptoKit
import Foundation
import Network
import Security

public enum LinkError: LocalizedError, Sendable {
    case badCode, oldCode, noConnection, refused, protocolError, timeout, identityChanged, needsConfirmation(Int), remote(String)

    public var errorDescription: String? {
        switch self {
        case .badCode: "This pairing code is not valid."
        case .oldCode: "This pairing code is from an older version. Run vault-link pair again."
        case .noConnection: "The Mac cannot be reached. Check that vault-link runs and that both devices are on the same network or VPN."
        case .refused: "The Mac does not know this phone. Pair again."
        case .protocolError: "The Mac sent an unexpected answer."
        case .timeout: "The Mac did not answer in time. The macOS firewall may block vault-link."
        case .identityChanged: "One of the folders is not the one that was linked. Nothing was synced."
        case .needsConfirmation(let count): "\(count) files would be moved to the trash folder. Confirm this in the app."
        case .remote(let text): text
        }
    }
}

/// Everything a phone needs to reach and recognise one Mac.
public struct PairingCode: Codable, Equatable, Sendable {
    public var hosts: [String]
    public var port: UInt16
    public var pin: Data
    /// Never sent. Only a proof derived from it is.
    public var secret: Data

    public init(hosts: [String], port: UInt16, pin: Data, secret: Data) {
        (self.hosts, self.port, self.pin, self.secret) = (hosts, port, pin, secret)
    }

    public init(text: String) throws {
        let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if body.hasPrefix("vaultlink1:") { throw LinkError.oldCode }
        guard body.hasPrefix("vaultlink2:"), let data = Data(base64Encoded: String(body.dropFirst(11))),
              let code = try? JSONDecoder().decode(PairingCode.self, from: data),
              code.pin.count == 32, code.secret.count == 32, !code.hosts.isEmpty, code.port > 0 else { throw LinkError.badCode }
        self = code
    }

    public var text: String { "vaultlink2:" + (try! JSONEncoder().encode(self)).base64EncodedString() }
}

public struct Request: Codable, Sendable {
    public enum Operation: String, Codable, Sendable { case hello, proof, vaults, manifest, read, write, trash }
    public var operation: Operation
    public var vault: String?, path: String?, expected: String?, modified: Double?
    /// Hello only.
    public var version: Int?, keyId: String?
    public init(_ operation: Operation, vault: String? = nil, path: String? = nil, expected: String? = nil, modified: Double? = nil, version: Int? = nil, keyId: String? = nil) {
        (self.operation, self.vault, self.path, self.expected, self.modified) = (operation, vault, path, expected, modified)
        (self.version, self.keyId) = (version, keyId)
    }
}

public struct Response: Codable, Sendable {
    public var error: String?, modified: Double?
    public init(error: String? = nil, modified: Double? = nil) { (self.error, self.modified) = (error, modified) }
}

/// Length-prefixed messages over one TLS connection: a JSON header and a raw body.
public final class Channel: Sendable {
    let connection: NWConnection
    static let queue = DispatchQueue(label: "vault-link")
    static let maxHeader = 16_384

    /// Tests use this to see every byte that is sent.
    let tap: (@Sendable (Data) -> Void)?

    init(_ connection: NWConnection, tap: (@Sendable (Data) -> Void)? = nil) { (self.connection, self.tap) = (connection, tap) }

    func start(timeout: Double) async throws {
        try await Self.within(timeout, cancel: { self.connection.cancel() }) {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                let once = Once(continuation)
                self.connection.stateUpdateHandler = { state in
                    switch state {
                    case .ready: once.resume(.success(()))
                    case .failed, .cancelled, .waiting: once.resume(.failure(LinkError.noConnection))
                    default: break
                    }
                }
                self.connection.start(queue: Self.queue)
            }
        }
    }

    public func close() { connection.cancel() }

    func send<H: Encodable>(_ header: H, body: Data = Data()) async throws {
        let head = try JSONEncoder().encode(header)
        var packet = Data()
        withUnsafeBytes(of: UInt32(head.count).bigEndian) { packet.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt32(body.count).bigEndian) { packet.append(contentsOf: $0) }
        packet.append(head)
        packet.append(body)
        tap?(packet)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            connection.send(content: packet, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }

    func receive<H: Decodable>(_ type: H.Type, maxBody: Int) async throws -> (H, Data) {
        let sizes = try await bytes(8)
        let header = sizes.prefix(4).reduce(0) { $0 << 8 | Int($1) }, body = sizes.suffix(4).reduce(0) { $0 << 8 | Int($1) }
        guard header > 0, header <= Self.maxHeader, body <= maxBody else { throw LinkError.protocolError }
        let head = try JSONDecoder().decode(type, from: await bytes(header))
        return (head, body == 0 ? Data() : try await bytes(body))
    }

    private func bytes(_ count: Int) async throws -> Data {
        var result = Data()
        while result.count < count {
            let part: Data = try await withCheckedThrowingContinuation { continuation in
                connection.receive(minimumIncompleteLength: 1, maximumLength: min(count - result.count, 1 << 20)) { data, _, _, error in
                    if let data, !data.isEmpty { continuation.resume(returning: data) }
                    else { continuation.resume(throwing: error ?? LinkError.noConnection) }
                }
            }
            result.append(part)
        }
        return result
    }

    /// Cancelling the connection ends any pending read, so the losing task always finishes.
    static func within<T: Sendable>(_ seconds: Double, cancel: @escaping @Sendable () -> Void, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask(operation: work)
            group.addTask {
                try await Task.sleep(for: .seconds(seconds))
                cancel()
                throw LinkError.timeout
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }

    static func clientParameters(pin: Data) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, done in
            let chain = SecTrustCopyCertificateChain(sec_trust_copy_ref(trust).takeRetainedValue()) as? [SecCertificate]
            done(chain?.first.map { Data(SHA256.hash(data: SecCertificateCopyData($0) as Data)) == pin } ?? false)
        }, queue)
        return NWParameters(tls: tls)
    }

    static func serverParameters(identity: SecIdentity) -> NWParameters {
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity)!)
        return NWParameters(tls: tls)
    }
}

private final class Once: @unchecked Sendable {
    private var continuation: CheckedContinuation<Void, Error>?
    private let lock = NSLock()
    init(_ continuation: CheckedContinuation<Void, Error>) { self.continuation = continuation }
    func resume(_ result: Result<Void, Error>) {
        lock.withLock {
            continuation?.resume(with: result)
            continuation = nil
        }
    }
}
