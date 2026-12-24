import Foundation
import Security
import UIKit
import VaultLink

struct LinkedVault: Codable, Identifiable, Equatable {
    var name: String
    var bookmark: Data
    var state: LinkState
    var id: String { name }
}

/// The pairing secret stays in the keychain of this phone and is never backed up to another device.
enum PairingStore {
    private static var query: [CFString: Any] { [kSecClass: kSecClassGenericPassword, kSecAttrService: "vault-link", kSecAttrAccount: "mac"] }

    static func load() -> PairingCode? {
        var result: CFTypeRef?
        guard SecItemCopyMatching(query.merging([kSecReturnData: true]) { $1 } as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data else { return nil }
        return try? JSONDecoder().decode(PairingCode.self, from: data)
    }

    static func save(_ code: PairingCode) throws {
        delete()
        let item = query.merging([kSecValueData: try JSONEncoder().encode(code), kSecAttrAccessible: kSecAttrAccessibleWhenUnlockedThisDeviceOnly]) { $1 }
        guard SecItemAdd(item as CFDictionary, nil) == errSecSuccess else { throw CocoaError(.fileWriteUnknown) }
    }

    static func delete() { SecItemDelete(query as CFDictionary) }
}

@MainActor
final class LinkEngine {
    private static var busy = false
    private nonisolated static let folder = URL.applicationSupportDirectory.appending(path: "links")

    func vaults() throws -> [LinkedVault] {
        guard FileManager.default.fileExists(atPath: Self.folder.path) else { return [] }
        return try FileManager.default.contentsOfDirectory(at: Self.folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "json" }
            .map { try JSONDecoder().decode(LinkedVault.self, from: Data(contentsOf: $0)) }
            .sorted { $0.name < $1.name }
    }

    func available() async throws -> [String] {
        guard let code = PairingStore.load() else { throw LinkError.badCode }
        let client = try await LinkClient.connect(code)
        defer { Task { await client.close() } }
        return try await client.vaults()
    }

    func link(_ name: String, to folder: URL) async throws {
        guard let code = PairingStore.load() else { throw LinkError.badCode }
        let bookmark = try Vault.bookmark(for: folder)
        let client = try await LinkClient.connect(code)
        defer { Task { await client.close() } }
        let remote = try await client.manifest(name).identity
        let local = try await Vault.open(bookmark) { try await FileStore(root: $0.folder).createIdentity() }
        try Self.save(LinkedVault(name: name, bookmark: bookmark, state: LinkState(localIdentity: local, remoteIdentity: remote)))
    }

    /// Forgets the link. No file on either device is removed.
    func unlink(_ vault: LinkedVault) throws { try FileManager.default.removeItem(at: Self.file(vault.name)) }

    func sync(_ vault: LinkedVault, allowRemovals: Bool = false, progress: @escaping @Sendable (Int, Int) -> Void = { _, _ in }) async throws -> LinkReport {
        guard let code = PairingStore.load() else { throw LinkError.badCode }
        guard !Self.busy else { throw LinkError.remote("A sync is already running.") }
        Self.busy = true
        // A locked phone closes its files, so a long sync keeps the screen on.
        UIApplication.shared.isIdleTimerDisabled = true
        defer { (Self.busy, UIApplication.shared.isIdleTimerDisabled) = (false, false) }
        return try await Vault.open(vault.bookmark) { opened in
            let store = try FileStore(root: opened.folder, cache: vault.state.cache)
            let client = try await LinkClient.connect(code)
            defer { Task { await client.close() } }
            var state = vault.state
            return try await client.sync(vault.name, store: store, state: &state, allowRemovals: allowRemovals, stamp: Self.stamp(), progress: progress) { state in
                try Self.save(LinkedVault(name: vault.name, bookmark: vault.bookmark, state: state))
            }
        }
    }

    /// For the Shortcuts action: returns problems instead of failing.
    func syncAll() async -> [String] {
        guard PairingStore.load() != nil else { return [] }
        do {
            var problems: [String] = []
            for vault in try vaults() {
                do { problems += try await sync(vault).problems.map { "\(vault.name): \($0)" } } catch { problems.append("\(vault.name): \(error.localizedDescription)") }
            }
            return problems
        } catch { return [error.localizedDescription] }
    }

    /// For the "Sync with Mac" action: the same sync as the app button, without removals that need confirmation.
    func syncEach() async throws -> [(vault: String, outcome: LinkOutcome)] {
        guard PairingStore.load() != nil else { throw LinkError.remote("This iPhone is not paired with a Mac. Pair it in the app.") }
        var results: [(vault: String, outcome: LinkOutcome)] = []
        for vault in try vaults() {
            do { results.append((vault.name, .synced(try await sync(vault)))) } catch { results.append((vault.name, LinkOutcome(error))) }
        }
        return results
    }

    private nonisolated static func file(_ name: String) -> URL {
        folder.appending(path: FileStore.hash(Data(name.utf8)) + ".json")
    }

    private nonisolated static func save(_ vault: LinkedVault) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var target = folder
        try target.setResourceValues(values)
        try JSONEncoder().encode(vault).write(to: file(vault.name), options: [.atomic, .completeFileProtection])
    }

    private static func stamp() -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HHmmss"
        return format.string(from: .now)
    }
}
