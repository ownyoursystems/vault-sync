import Foundation

public struct FileInfo: Codable, Equatable, Sendable {
    public let hash: String
    public let size: Int
    public let modified: Double
    public init(hash: String, size: Int, modified: Double) { (self.hash, self.size, self.modified) = (hash, size, modified) }
}

public struct Manifest: Codable, Equatable, Sendable {
    public var identity: String
    public var files: [String: FileInfo]
    /// Present on disk but not synced, for example too large.
    public var skipped: Set<String>
    public init(identity: String, files: [String: FileInfo], skipped: Set<String> = []) {
        (self.identity, self.files, self.skipped) = (identity, files, skipped)
    }
}

public enum LinkAction: Equatable, Sendable {
    case send, fetch, trashLocal, trashRemote, keepBoth
}

public struct LinkPlan: Equatable, Sendable {
    public var actions: [String: LinkAction] = [:]
    /// Files already equal on both sides.
    public var equal: [String: String] = [:]
    /// Gone on both sides.
    public var forgotten: Set<String> = []
    public var skipped: Set<String> = []
    public var removals: Int { actions.values.count { $0 == .trashLocal || $0 == .trashRemote } }
    public func needsConfirmation(baseCount: Int) -> Bool {
        removals > 10 || (removals > 1 && removals * 10 > baseCount) || (removals > 0 && removals >= baseCount)
    }
}

public enum LinkPlanner {
    public static func plan(local: Manifest, remote: Manifest, base: [String: String]) -> LinkPlan {
        var plan = LinkPlan()
        let all = Set(local.files.keys).union(remote.files.keys).union(base.keys)
        var spellings: [String: Set<String>] = [:]
        for path in all.union(local.skipped).union(remote.skipped) {
            // Compare every parent too: "A/x.md" and "a/y.md" need the same folder on a Mac.
            var prefix = ""
            for part in path.split(separator: "/") {
                prefix += "/" + part
                spellings[prefix.lowercased(), default: []].insert(prefix)
            }
        }
        // Refused names, symbolic links and oversized files exist on one side only, so they are not in `all`.
        plan.skipped.formUnion(local.skipped.union(remote.skipped))
        for path in all {
            var prefix = "", clash = false
            for part in path.split(separator: "/") {
                prefix += "/" + part
                if spellings[prefix.lowercased()]!.count > 1 { clash = true }
            }
            if clash || isSkipped(path, local.skipped.union(remote.skipped)) {
                plan.skipped.insert(path)
                continue
            }
            let l = local.files[path]?.hash, r = remote.files[path]?.hash, b = base[path]
            if l == r {
                if let l { plan.equal[path] = l } else { plan.forgotten.insert(path) }
            } else if l == b {
                plan.actions[path] = r == nil ? .trashLocal : .fetch
            } else if r == b {
                plan.actions[path] = l == nil ? .trashRemote : .send
            } else if l == nil {
                plan.actions[path] = .fetch
            } else if r == nil {
                plan.actions[path] = .send
            } else {
                plan.actions[path] = .keepBoth
            }
        }
        return plan
    }

    /// A skipped folder, such as a symbolic link, skips everything below it.
    private static func isSkipped(_ path: String, _ skipped: Set<String>) -> Bool {
        var prefix = ""
        for part in path.split(separator: "/") {
            prefix += (prefix.isEmpty ? "" : "/") + part
            if skipped.contains(prefix) { return true }
        }
        return false
    }

    public static func conflictName(_ path: String, stamp: String) -> String {
        let name = path.split(separator: "/").last.map(String.init) ?? path
        let folder = path.dropLast(name.count)
        guard let dot = name.lastIndex(of: "."), dot != name.startIndex else { return "\(folder)\(name) (iPhone conflict \(stamp))" }
        return "\(folder)\(name[..<dot]) (iPhone conflict \(stamp))\(name[dot...])"
    }
}
