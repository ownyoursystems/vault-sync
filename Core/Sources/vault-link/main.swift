import AppKit
import CoreImage.CIFilterBuiltins
import CryptoKit
import Foundation
import VaultLink

struct Phone: Codable {
    var keyId: String
    /// The auth key. A secret at rest, protected by the file permissions of the config.
    var key: Data
}

struct Config: Codable {
    var port: UInt16 = 47321
    var vaults: [String: String] = [:]
    var phones: [String: Phone] = [:]
    /// Pairings of the old version, which stored only a hash. Dropped at load.
    var dropped = 0

    enum CodingKeys: String, CodingKey { case port, vaults, phones }

    init() {}

    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        port = try values.decode(UInt16.self, forKey: .port)
        vaults = try values.decode([String: String].self, forKey: .vaults)
        if let current = try? values.decode([String: Phone].self, forKey: .phones) {
            phones = current
        } else {
            dropped = (try? values.decode([String: Data].self, forKey: .phones))?.count ?? 0
        }
    }
}

let usage = """
vault-link add <name> <folder>   share a vault folder
vault-link remove <name>         stop sharing it; files stay
vault-link pair <phone-name>     show a pairing code
    --host <name or address>     use this address instead of all found ones
    --text                       print the code instead of showing it
vault-link unpair <phone-name>   revoke a phone
vault-link status                show vaults and phones
vault-link serve                 run until stopped
    --bind <address>             listen on this address only, for example a VPN address
"""

let home = ProcessInfo.processInfo.environment["VAULT_LINK_HOME"].map { URL(filePath: $0) }
    ?? URL.applicationSupportDirectory.appending(path: "vault-link")
let configFile = home.appending(path: "config.json")

@Sendable func load() throws -> Config {
    guard FileManager.default.fileExists(atPath: configFile.path) else { return Config() }
    return try JSONDecoder().decode(Config.self, from: Data(contentsOf: configFile))
}

func save(_ config: Config) throws {
    try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    let draft = home.appending(path: "config.tmp")
    try MacIdentity.writePrivate(JSONEncoder().encode(config), to: draft)
    _ = try FileManager.default.replaceItemAt(configFile, withItemAt: draft)
    MacIdentity.tighten(home)
}

/// Re-reads the pairings only when the config file changed, so unpair from another process is seen at once.
final class PairingCache: @unchecked Sendable {
    private let lock = NSLock()
    private var stamp: Date?
    private var keys: [String: Data] = [:]

    func key(_ keyId: String) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        let modified = (try? FileManager.default.attributesOfItem(atPath: configFile.path))?[.modificationDate] as? Date
        if modified == nil || modified != stamp {
            keys = Dictionary((try? load())?.phones.values.map { ($0.keyId, $0.key) } ?? [], uniquingKeysWith: { first, _ in first })
            stamp = modified
        }
        return keys[keyId]
    }
}

func fail(_ text: String) -> Never {
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

/// IPv4 addresses of this Mac, private VPN included.
func addresses() -> [String] {
    var list: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&list) == 0 else { return [] }
    defer { freeifaddrs(list) }
    var result: [String] = []
    for entry in sequence(first: list, next: { $0?.pointee.ifa_next }) {
        guard let item = entry?.pointee, let address = item.ifa_addr, address.pointee.sa_family == UInt8(AF_INET),
              item.ifa_flags & UInt32(IFF_LOOPBACK) == 0, item.ifa_flags & UInt32(IFF_UP) != 0 else { continue }
        var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        if getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count), nil, 0, NI_NUMERICHOST) == 0 {
            let value = String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            if !value.hasPrefix("169.254.") { result.append(value) }
        }
    }
    return result
}

@MainActor func showQR(_ text: String) {
    let filter = CIFilter.qrCodeGenerator()
    filter.message = Data(text.utf8)
    guard let image = filter.outputImage?.transformed(by: CGAffineTransform(scaleX: 6, y: 6)) else { return }
    let picture = NSCIImageRep(ciImage: image)
    let view = NSImage(size: picture.size)
    view.addRepresentation(picture)
    // Shown in a window, never written to disk.
    let app = NSApplication.shared
    app.setActivationPolicy(.regular)
    let alert = NSAlert()
    alert.messageText = "Scan with Vault Sync on your iPhone"
    alert.informativeText = "This code is a secret. Close the window after scanning."
    let box = NSImageView(image: view)
    box.frame = NSRect(origin: .zero, size: picture.size)
    alert.accessoryView = box
    app.activate()
    alert.runModal()
}

let arguments = Array(CommandLine.arguments.dropFirst())
MacIdentity.tighten(home)
do {
    var config = try load()
    if config.dropped > 0 {
        print("Dropped \(config.dropped) old pairing(s). Pair these phones again with vault-link pair.")
        config.dropped = 0
        try save(config)
    }
    switch (arguments.first, arguments.count) {
    case ("add", 3):
        let folder = URL(filePath: arguments[2]).standardizedFileURL
        guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true else { fail("Not a folder: \(folder.path)") }
        _ = try await FileStore(root: folder).createIdentity()
        config.vaults[arguments[1]] = folder.path
        try save(config)
        print("Shared \(arguments[1]). Restart vault-link serve.")
    case ("remove", 2):
        config.vaults[arguments[1]] = nil
        try save(config)
    case ("pair", 2...):
        let host = arguments.firstIndex(of: "--host").flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
        let secret = try LinkAuth.random()
        let code = PairingCode(hosts: host.map { [$0] } ?? addresses(), port: config.port, pin: try MacIdentity.load(in: home).pin, secret: secret)
        guard !code.hosts.isEmpty else { fail("This Mac has no network address.") }
        let key = LinkAuth.authKey(secret: secret)
        config.phones[arguments[1]] = Phone(keyId: LinkAuth.keyId(key), key: key)
        try save(config)
        if arguments.contains("--text") { print(code.text) } else { showQR(code.text) }
    case ("unpair", 2):
        config.phones[arguments[1]] = nil
        try save(config)
    case ("status", 1):
        for (name, path) in config.vaults.sorted(by: { $0.key < $1.key }) { print("vault \(name): \(path)") }
        for name in config.phones.keys.sorted() { print("phone \(name)") }
    case ("serve", 1), ("serve", 3):
        let bind = arguments.count == 3 && arguments[1] == "--bind" ? arguments[2] : nil
        if arguments.count == 3, bind == nil { fail(usage) }
        if let bind, bind != "127.0.0.1", !addresses().contains(bind) { fail("Not an address of this Mac: \(bind)") }
        guard !config.vaults.isEmpty else { fail("Add a vault first.\n\n\(usage)") }
        var stores: [String: FileStore] = [:]
        for (name, path) in config.vaults {
            let store = try FileStore(root: URL(filePath: path))
            _ = try await store.identity()
            await store.pruneTrash()
            stores[name] = store
        }
        let pairings = PairingCache()
        let macIdentity = try MacIdentity.load(in: home)
        let server = LinkServer(stores: stores, identity: try macIdentity.identity(), pin: macIdentity.pin) { pairings.key($0) }
        let port = try await server.start(port: config.port, address: bind)
        print("Serving \(stores.count) vaults on \(bind ?? "all addresses"), port \(port).")
        fflush(stdout)
        while true { try await Task.sleep(for: .seconds(86400)) }
    default:
        fail(usage)
    }
} catch {
    fail(error.localizedDescription)
}
