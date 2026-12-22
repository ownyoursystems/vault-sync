import Foundation
import VaultSyncCore

enum VaultError: LocalizedError {
    case noFolder, folderUnavailable, changed

    var errorDescription: String? {
        switch self {
        case .noFolder: "Choose your daily notes folder first."
        case .folderUnavailable: "The folder cannot be opened. Choose it again."
        case .changed: "The note changed after the preview. Nothing was written."
        }
    }
}

struct DailyNotes {
    var files: [Day: URL] = [:]
    var duplicates: Set<Day> = []
    var notDownloaded: Set<Day> = []
}

struct Vault {
    let folder: URL

    static func bookmark(for folder: URL) throws -> Data {
        guard folder.startAccessingSecurityScopedResource() else { throw VaultError.folderUnavailable }
        defer { folder.stopAccessingSecurityScopedResource() }
        return try folder.bookmarkData()
    }

    /// Access lasts only as long as `work` runs. A stale bookmark is an error, never an empty folder.
    @MainActor
    static func open<T>(_ bookmark: Data?, _ work: (Vault) async throws -> T) async throws -> T {
        guard let bookmark else { throw VaultError.noFolder }
        var stale = false
        guard let folder = try? URL(resolvingBookmarkData: bookmark, bookmarkDataIsStale: &stale), !stale,
              folder.startAccessingSecurityScopedResource() else { throw VaultError.folderUnavailable }
        defer { folder.stopAccessingSecurityScopedResource() }
        guard (try? folder.checkResourceIsReachable()) == true else { throw VaultError.folderUnavailable }
        return try await work(Vault(folder: folder))
    }

    /// App Review guideline 5.1.3: personal health information may not be stored in iCloud.
    var isInICloud: Bool {
        FileManager.default.isUbiquitousItem(at: folder) || folder.path.contains("/Mobile Documents/")
    }

    func dailyNotes() throws -> DailyNotes {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey, .ubiquitousItemDownloadingStatusKey]
        var failure: Error?
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: keys, errorHandler: {
            failure = $1
            return false
        }) else { throw VaultError.folderUnavailable }
        var found = DailyNotes()
        for case let url as URL in walker {
            let name = url.lastPathComponent
            if name.hasPrefix(".") {
                if name.hasSuffix(".md.icloud"), let day = Day(String(name.dropFirst().dropLast(10))) { found.notDownloaded.insert(day) }
                walker.skipDescendants()
                continue
            }
            guard url.pathExtension == "md", let day = Day(url.deletingPathExtension().lastPathComponent) else { continue }
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isRegularFile == true, values.isSymbolicLink != true else { continue }
            if let status = values.ubiquitousItemDownloadingStatus, status != .current {
                found.notDownloaded.insert(day)
            } else if found.files.updateValue(url, forKey: day) != nil {
                found.duplicates.insert(day)
            }
        }
        if let failure { throw failure }
        return found
    }

    func read(_ url: URL) throws -> Data {
        try coordinate { coordinator, error in
            var result: Result<Data, Error>?
            coordinator.coordinate(readingItemAt: url, options: [], error: error) { target in
                result = Result { try Data(contentsOf: target) }
            }
            return result
        }
    }

    /// Writes only if the file still holds exactly the bytes shown in the preview.
    func write(_ data: Data, to url: URL, replacing expected: Data) throws {
        try coordinate { coordinator, error in
            var result: Result<Void, Error>?
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: error) { target in
                result = Result {
                    guard try Data(contentsOf: target) == expected else { throw VaultError.changed }
                    let created = try FileManager.default.attributesOfItem(atPath: target.path)[.creationDate]
                    try data.write(to: target, options: .atomic)
                    if let created { try? FileManager.default.setAttributes([.creationDate: created], ofItemAtPath: target.path) }
                }
            }
            return result
        }
    }

    private func coordinate<T>(_ body: (NSFileCoordinator, NSErrorPointer) -> Result<T, Error>?) throws -> T {
        var error: NSError?
        let result = body(NSFileCoordinator(), &error)
        if let error { throw error }
        guard let result else { throw VaultError.folderUnavailable }
        return try result.get()
    }
}
