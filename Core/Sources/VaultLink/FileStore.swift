import CryptoKit
import Foundation

public enum StoreError: String, Error, Codable, Sendable, LocalizedError {
    case badPath, changed, missing, tooLarge, inICloud, unreadableFolder, identityMissing

    public var errorDescription: String? {
        switch self {
        case .badPath: "The path is not allowed."
        case .changed: "The file changed in the meantime."
        case .missing: "The file does not exist."
        case .tooLarge: "The file is larger than 100 MB."
        case .inICloud: "This folder is in iCloud. Choose a folder outside iCloud."
        case .unreadableFolder: "The folder cannot be read."
        case .identityMissing: "The folder lost its identity file. It may be a different folder, so nothing was synced."
        }
    }
}

/// All disk access for one vault folder.
public actor FileStore {
    public static let maxFileSize = 100_000_000
    private static let identityName = ".vault-link-id"
    private static let trashName = ".vault-link-trash"
    private let root: URL
    private let files = FileManager.default
    private var cache: [String: FileInfo]
    /// Tests use this to edit a file at the worst moment.
    private var beforeChange: (@Sendable () -> Void)?
    func setBeforeChange(_ hook: (@Sendable () -> Void)?) { beforeChange = hook }

    public init(root: URL, cache: [String: FileInfo] = [:]) throws {
        self.root = root.resolvingSymlinksInPath().standardizedFileURL
        self.cache = cache
        if FileManager.default.isUbiquitousItem(at: root) || self.root.path.contains("/Mobile Documents/") { throw StoreError.inICloud }
    }

    public static func hash(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    /// Creates the identity once, when the folder is first linked.
    public func createIdentity() throws -> String {
        if let existing = try? identity() { return existing }
        let id = UUID().uuidString
        try Data(id.utf8).write(to: root.appending(path: Self.identityName), options: .withoutOverwriting)
        return id
    }

    public func identity() throws -> String {
        guard let data = try? Data(contentsOf: root.appending(path: Self.identityName)),
              let id = UUID(uuidString: String(decoding: data, as: UTF8.self)) else { throw StoreError.identityMissing }
        return id.uuidString
    }

    public func manifest() throws -> Manifest {
        var result = Manifest(identity: try identity(), files: [:])
        try walk(root, prefix: "", into: &result)
        cache = result.files
        return result
    }

    private func walk(_ folder: URL, prefix: String, into result: inout Manifest) throws {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]
        for url in try files.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys)) {
            let name = url.lastPathComponent
            if name.hasPrefix(".") { continue }
            let path = (prefix + name).precomposedStringWithCanonicalMapping
            let values = try url.resourceValues(forKeys: keys)
            if values.isSymbolicLink == true {
                result.skipped.insert(path)
                continue
            }
            if values.isDirectory == true {
                try walk(url, prefix: path + "/", into: &result)
            } else if values.isRegularFile == true {
                let size = values.fileSize ?? 0, modified = values.contentModificationDate?.timeIntervalSince1970 ?? 0
                if size > Self.maxFileSize || (try? location(path)) == nil {
                    result.skipped.insert(path)
                } else if let known = cache[path], known.size == size, known.modified == modified, Date.now.timeIntervalSince1970 - modified > 5 {
                    result.files[path] = known
                } else {
                    // Any read error stops the whole manifest: an unreadable file must never look deleted.
                    let data = try Data(contentsOf: url)
                    result.files[path] = FileInfo(hash: Self.hash(data), size: data.count, modified: modified)
                }
            }
        }
    }

    public func read(_ path: String) throws -> (data: Data, modified: Double) {
        let url = try location(path)
        guard let data = try contents(url) else { throw StoreError.missing }
        let date = try files.attributesOfItem(atPath: url.path)[.modificationDate] as? Date
        return (data, date?.timeIntervalSince1970 ?? 0)
    }

    /// `expected` is the hash of the content being replaced, or nil when the file must not exist.
    public func write(_ path: String, data: Data, modified: Double, expected: String?) throws {
        guard data.count <= Self.maxFileSize else { throw StoreError.tooLarge }
        let url = try location(path)
        let folder = url.deletingLastPathComponent()
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let temporary = folder.appending(path: ".vault-link-\(UUID().uuidString)")
        var ours = true
        // After a swap the temporary file may hold the user's text, so it is removed only when it is ours.
        defer { if ours { try? files.removeItem(at: temporary) } }
        try data.write(to: temporary, options: .withoutOverwriting)
        try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: modified)], ofItemAtPath: temporary.path)
        let current = try contents(url)
        guard current.map(Self.hash) == expected else { throw StoreError.changed }
        beforeChange?()
        if current != nil {
            // Swap, then look at what came out. An edit made after the check above is put back.
            guard renamex_np(temporary.path, url.path, UInt32(RENAME_SWAP)) == 0 else { throw StoreError.changed }
            ours = false
            guard try contents(temporary).map(Self.hash) == expected else {
                guard renamex_np(temporary.path, url.path, UInt32(RENAME_SWAP)) == 0 else {
                    try keep(temporary, path: path)
                    throw StoreError.changed
                }
                if try contents(temporary).map(Self.hash) == Self.hash(data) { ours = true } else { try keep(temporary, path: path) }
                throw StoreError.changed
            }
            try keep(temporary, path: path)
        } else {
            // Fails if the file appeared meanwhile.
            guard renamex_np(temporary.path, url.path, UInt32(RENAME_EXCL)) == 0 else { throw StoreError.changed }
        }
    }

    public func trash(_ path: String, expected: String) throws {
        let url = try location(path)
        guard let current = try contents(url) else { throw StoreError.missing }
        guard Self.hash(current) == expected else { throw StoreError.changed }
        beforeChange?()
        let kept = try keep(url, path: path)
        // An edit made after the check goes back, unless a new file already took the name. Then it stays in the trash folder.
        guard try contents(kept).map(Self.hash) == expected else {
            _ = renamex_np(kept.path, url.path, UInt32(RENAME_EXCL))
            throw StoreError.changed
        }
    }

    /// Removes trash folders older than 30 days. Only folders named by this class are touched.
    public func pruneTrash(now: Date = .now) {
        let trash = root.appending(path: Self.trashName)
        for name in (try? files.contentsOfDirectory(atPath: trash.path)) ?? [] {
            guard let stamp = Double(name), now.timeIntervalSince1970 - stamp > 30 * 86400 else { continue }
            try? files.removeItem(at: trash.appending(path: name))
        }
    }

    @discardableResult
    private func keep(_ url: URL, path: String) throws -> URL {
        let day = String(Int(Date.now.timeIntervalSince1970 / 86400) * 86400)
        let target = root.appending(path: "\(Self.trashName)/\(day)/\(UUID().uuidString.prefix(8))/\(path)")
        try files.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        try files.moveItem(at: url, to: target)
        return target
    }

    /// Nil only when the file does not exist. Every other problem is an error.
    private func contents(_ url: URL) throws -> Data? {
        var info = stat()
        if lstat(url.path, &info) != 0 {
            if errno == ENOENT || errno == ENOTDIR { return nil }
            throw StoreError.unreadableFolder
        }
        guard info.st_mode & S_IFMT == S_IFREG else { throw StoreError.badPath }
        return try Data(contentsOf: url)
    }

    private func location(_ path: String) throws -> URL {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        guard !path.isEmpty, path.utf8.count < 900, path == path.precomposedStringWithCanonicalMapping,
              parts.allSatisfy({ !$0.isEmpty && !$0.hasPrefix(".") && $0.utf8.count <= 250 }),
              !path.unicodeScalars.contains(where: { $0.value < 32 || $0 == "\\" || $0 == ":" || $0.properties.generalCategory == .format || $0.properties.isDefaultIgnorableCodePoint }) else { throw StoreError.badPath }
        var url = root
        for part in parts.dropLast() {
            url.append(path: String(part), directoryHint: .isDirectory)
            var info = stat()
            if lstat(url.path, &info) == 0, info.st_mode & S_IFMT != S_IFDIR { throw StoreError.badPath }
        }
        return url.appending(path: String(parts.last!), directoryHint: .notDirectory)
    }
}
