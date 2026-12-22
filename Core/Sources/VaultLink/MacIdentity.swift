#if os(macOS)
import CryptoKit
import Foundation
import Security

/// The Mac's own certificate, made once with the system openssl and kept in a private folder.
public struct MacIdentity: Sendable {
    public let pin: Data
    private let archive: Data, password: String

    public static func load(in folder: URL) throws -> MacIdentity {
        let files = FileManager.default
        try files.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        Self.tighten(folder)
        let archive = folder.appending(path: "identity.p12"), secret = folder.appending(path: "identity.pass")
        if !files.fileExists(atPath: archive.path) {
            let password = Data((0..<32).map { _ in UInt8.random(in: 0...255) }).base64EncodedString()
            try writePrivate(Data(password.utf8), to: secret)
            let key = folder.appending(path: "key.tmp"), certificate = folder.appending(path: "cert.tmp"), draft = folder.appending(path: "p12.tmp")
            defer { for url in [key, certificate, draft] { try? files.removeItem(at: url) } }
            try firstUsable {
                for url in [key, certificate, draft] { try writePrivate(Data(), to: url) }
                try openssl(["req", "-x509", "-newkey", "ec", "-pkeyopt", "ec_paramgen_curve:prime256v1", "-pkeyopt", "ec_param_enc:named_curve", "-nodes", "-sha256", "-days", "3650",
                             "-subj", "/CN=vault-link", "-keyout", key.path, "-out", certificate.path])
                try openssl(["pkcs12", "-export", "-inkey", key.path, "-in", certificate.path, "-out", draft.path, "-passout", "file:\(secret.path)"])
            } check: {
                _ = try importIdentity(try Data(contentsOf: draft), password)
            }
            try files.moveItem(at: draft, to: archive)
        }
        Self.tighten(folder)
        let password = String(decoding: try Data(contentsOf: secret), as: UTF8.self)
        let data = try Data(contentsOf: archive)
        var certificate: SecCertificate?
        guard SecIdentityCopyCertificate(try importIdentity(data, password), &certificate) == errSecSuccess, let certificate else { throw CocoaError(.fileReadCorruptFile) }
        return MacIdentity(pin: Data(SHA256.hash(data: SecCertificateCopyData(certificate) as Data)), archive: data, password: password)
    }

    /// macOS cannot import about 1 in 250 archives made by the system openssl, and for such an archive it never can.
    /// A new one is therefore checked before it is kept.
    static func firstUsable(attempts: Int = 8, make: () throws -> Void, check: () throws -> Void) throws {
        for attempt in 1...attempts {
            try make()
            do { return try check() } catch where attempt < attempts { continue }
        }
    }

    public func identity() throws -> SecIdentity { try Self.importIdentity(archive, password) }

    public static func writePrivate(_ data: Data, to url: URL) throws {
        guard FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600]) else { throw CocoaError(.fileWriteUnknown) }
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// 0700 for the folder and 0600 for the files in it, also when they existed before.
    public static func tighten(_ folder: URL) {
        let files = FileManager.default
        guard files.fileExists(atPath: folder.path) else { return }
        try? files.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
        for name in ["identity.p12", "identity.pass", "config.json"] where files.fileExists(atPath: folder.appending(path: name).path) {
            try? files.setAttributes([.posixPermissions: 0o600], ofItemAtPath: folder.appending(path: name).path)
        }
    }

    private static func importIdentity(_ data: Data, _ password: String) throws -> SecIdentity {
        var items: CFArray?
        // Memory only: nothing is added to the login keychain.
        let options: [CFString: Any] = [kSecImportExportPassphrase: password, kSecImportToMemoryOnly: true]
        guard SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess,
              let first = (items as? [[String: Any]])?.first, let identity = first[kSecImportItemIdentity as String] else { throw CocoaError(.fileReadCorruptFile) }
        return identity as! SecIdentity
    }

    private static func openssl(_ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: "/usr/bin/openssl")
        process.arguments = arguments
        process.standardError = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw CocoaError(.executableLoad) }
    }
}
#endif
