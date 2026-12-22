import Foundation

public enum NoteError: Error, Equatable, Sendable {
    case notUTF8
    case unclosedFrontmatter
    case duplicateKey
    case unreadableValue
    case brokenMarkers
}

/// Edits one frontmatter key and one marked section. Every other byte stays as it was.
public struct Note: Equatable, Sendable {
    public static let startMarker = "%% vault-sync:start %%"
    public static let endMarker = "%% vault-sync:end %%"

    public private(set) var bytes: [UInt8]

    public init(data: Data) throws {
        guard String(validating: data, as: UTF8.self) != nil else { throw NoteError.notUTF8 }
        bytes = Array(data)
    }

    public var data: Data { Data(bytes) }

    private struct Line { let start: Int, end: Int, next: Int }

    private func lines() -> [Line] {
        var result: [Line] = [], start = 0
        while start < bytes.count {
            let feed = bytes[start...].firstIndex(of: 10)
            var end = feed ?? bytes.count
            if feed != nil, end > start, bytes[end - 1] == 13 { end -= 1 }
            let next = feed.map { $0 + 1 } ?? bytes.count
            result.append(Line(start: start, end: end, next: next))
            start = next
        }
        return result
    }

    private func text(_ line: Line) -> String { String(decoding: bytes[line.start..<line.end], as: UTF8.self) }

    private var newline: String {
        guard let feed = bytes.firstIndex(of: 10) else { return "\n" }
        return feed > 0 && bytes[feed - 1] == 13 ? "\r\n" : "\n"
    }

    private var bomLength: Int { bytes.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0 }

    private static func isFence(_ text: String) -> Bool {
        text.hasPrefix("---") && text.dropFirst(3).allSatisfy { $0 == " " || $0 == "\t" }
    }

    /// Lines between the fences, plus the closing fence. Nil when the note has no frontmatter.
    private func frontmatter() throws -> (body: [Line], close: Line)? {
        let all = lines()
        guard let first = all.first else { return nil }
        let opening = String(decoding: bytes[min(first.start + bomLength, first.end)..<first.end], as: UTF8.self)
        guard Self.isFence(opening) else { return nil }
        guard let close = all.indices.dropFirst().first(where: { Self.isFence(text(all[$0])) }) else {
            throw NoteError.unclosedFrontmatter
        }
        return (Array(all[1..<close]), all[close])
    }

    private func keyLine(_ key: String) throws -> (line: Line, index: Int, body: [Line])? {
        guard let matter = try frontmatter() else { return nil }
        let hits = matter.body.indices.filter { index in
            let line = text(matter.body[index])
            guard let colon = line.firstIndex(of: ":") else { return false }
            var name = line[..<colon].trimmingCharacters(in: .whitespaces)
            if name.count > 1, let quote = name.first, quote == "\"" || quote == "'", name.last == quote {
                name = String(name.dropFirst().dropLast())
            }
            return !line.hasPrefix(" ") && !line.hasPrefix("\t") && name == key
        }
        guard hits.count < 2 else { throw NoteError.duplicateKey }
        return hits.first.map { (matter.body[$0], $0, matter.body) }
    }

    /// A plain one-line value, without quotes or a trailing comment. Nil when missing or empty.
    public func scalar(_ key: String) throws -> String? {
        guard let hit = try keyLine(key) else { return nil }
        let line = text(hit.line)
        var value = String(line[line.index(after: line.firstIndex(of: ":")!)...])
        if let comment = value.range(of: #"(^|\s)#.*$"#, options: .regularExpression) { value.removeSubrange(comment) }
        value = value.trimmingCharacters(in: .whitespaces)
        let following = hit.index + 1 < hit.body.count ? text(hit.body[hit.index + 1]) : ""
        if following.hasPrefix(" ") || following.hasPrefix("\t") || following.hasPrefix("- ") { throw NoteError.unreadableValue }
        if value.count > 1, let quote = value.first, quote == "\"" || quote == "'", value.last == quote {
            return String(value.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }
        return value.isEmpty || value == "null" || value == "~" ? nil : value
    }

    /// Fills a missing or empty key. Refuses to replace a value the user typed.
    public mutating func fill(_ key: String, with value: String) throws {
        guard try scalar(key) == nil else { throw NoteError.unreadableValue }
        if let hit = try keyLine(key) {
            let line = text(hit.line)
            let colon = line.firstIndex(of: ":")!
            let comment = line.range(of: #"\s#.*$"#, options: .regularExpression).map { String(line[$0]) } ?? ""
            replace(hit.line.start..<hit.line.end, with: "\(line[...colon]) \(value)\(comment)")
        } else if let matter = try frontmatter() {
            replace(matter.close.start..<matter.close.start, with: "\(key): \(value)\(newline)")
        } else {
            let eol = newline
            replace(bomLength..<bomLength, with: "---\(eol)\(key): \(value)\(eol)---\(eol)")
        }
    }

    /// Replaces a value only when it still is the one we last synced.
    public mutating func update(_ key: String, from old: String, to new: String) throws {
        guard let current = try scalar(key), current == old, let hit = try keyLine(key) else { throw NoteError.unreadableValue }
        let line = text(hit.line)
        let afterColon = line.index(after: line.firstIndex(of: ":")!)
        guard let range = line.range(of: old, range: afterColon..<line.endIndex) else { throw NoteError.unreadableValue }
        replace(hit.line.start..<hit.line.end, with: line.replacingCharacters(in: range, with: new))
    }

    private func markers() throws -> (start: Line, end: Line)? {
        let all = lines()
        let starts = all.filter { text($0).contains("vault-sync:start") }
        let ends = all.filter { text($0).contains("vault-sync:end") }
        if starts.isEmpty && ends.isEmpty { return nil }
        guard starts.count == 1, ends.count == 1, starts[0].start < ends[0].start,
              text(starts[0]).trimmingCharacters(in: .whitespaces) == Self.startMarker,
              text(ends[0]).trimmingCharacters(in: .whitespaces) == Self.endMarker else { throw NoteError.brokenMarkers }
        return (starts[0], ends[0])
    }

    public func section() throws -> String? {
        guard let found = try markers() else { return nil }
        return String(decoding: bytes[found.start.next..<found.end.start], as: UTF8.self)
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .newlines)
    }

    public mutating func setSection(_ content: String) throws {
        let eol = newline
        let body = content.replacingOccurrences(of: "\n", with: eol)
        if let found = try markers() {
            replace(found.start.next..<found.end.start, with: body + eol)
        } else {
            let glue = bytes.isEmpty ? "" : (bytes.last == 10 ? eol : eol + eol)
            replace(bytes.count..<bytes.count, with: "\(glue)\(Self.startMarker)\(eol)\(body)\(eol)\(Self.endMarker)\(eol)")
        }
    }

    private mutating func replace(_ range: Range<Int>, with text: String) {
        bytes.replaceSubrange(range, with: Array(text.utf8))
    }
}
