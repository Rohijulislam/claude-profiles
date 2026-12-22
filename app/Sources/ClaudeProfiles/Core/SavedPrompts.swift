import Foundation

// Saved prompts: text you'd otherwise type again. Each has a title, optional
// tags and, if you like, the kind of conversation it opens. {{name}} marks a
// part that changes each time and is asked for when the prompt is used;
// {{clipboard}} is filled with whatever you copied last.
//
// Everything stays on this Mac, in prompts.json in the app's support folder.

struct SavedPrompt: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var title: String
    var text: String
    var tags: [String] = []
    var pinned = false
    /// An AskMode ("chat", "code", "cowork"), or nil for whichever is chosen.
    var mode: String?
    var createdAt = Date()
    var updatedAt = Date()
    var lastUsed: Date?
    var useCount = 0
}

extension SavedPrompt {
    private enum Key: String, CodingKey {
        case id, title, text, tags, pinned, mode, createdAt, updatedAt, lastUsed, useCount
    }

    /// Only the text is required, so a file edited by hand, or written by an
    /// older or newer version, still reads.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Key.self)
        let text = try c.decode(String.self, forKey: .text)
        let created = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.init(id: try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString,
                  title: try c.decodeIfPresent(String.self, forKey: .title) ?? PromptLibrary.title(for: text),
                  text: text,
                  tags: try c.decodeIfPresent([String].self, forKey: .tags) ?? [],
                  pinned: try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false,
                  mode: try c.decodeIfPresent(String.self, forKey: .mode),
                  createdAt: created,
                  updatedAt: try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? created,
                  lastUsed: try c.decodeIfPresent(Date.self, forKey: .lastUsed),
                  useCount: try c.decodeIfPresent(Int.self, forKey: .useCount) ?? 0)
    }
}

enum PromptSort: String, CaseIterable, Identifiable {
    case recent, name, created
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recent: return "Recently Used"
        case .name: return "Name"
        case .created: return "Date Added"
        }
    }
}

enum PromptLibrary {
    /// Tests point this at a scratch folder.
    static var root: URL = Paths.toolDir
    static var file: URL { root.appendingPathComponent("prompts.json") }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()
    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .secondsSince1970
        return d
    }()

    /// A file that can't be read is set aside, never overwritten: these are
    /// words someone wrote.
    static func load() -> [SavedPrompt] {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return [] }
        if let data = try? Data(contentsOf: file), let list = try? decoder.decode([SavedPrompt].self, from: data) {
            return list
        }
        let aside = root.appendingPathComponent("prompts-unreadable-\(Int(Date().timeIntervalSince1970)).json")
        try? fm.moveItem(at: file, to: aside)
        return []
    }

    static func save(_ prompts: [SavedPrompt]) throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try encoder.encode(prompts).write(to: file, options: .atomic)
    }

    // MARK: Titles and tags

    /// A name from the prompt's first words, for when none is given.
    static func title(for text: String) -> String {
        let line = text.split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? ""
        let words = line.split(separator: " ")
        var out = words.prefix(6).joined(separator: " ")
        let cut = words.count > 6 || out.count > 48
        out = String(out.prefix(48)).trimmingCharacters(in: CharacterSet(charactersIn: " ,.;:"))
        return out.isEmpty ? "Untitled" : out + (cut ? "…" : "")
    }

    /// "work, #Email, email" → ["work", "Email"], spelled as they already are
    /// elsewhere in the library.
    static func tags(from field: String, known: [String] = []) -> [String] {
        var out: [String] = []
        for part in field.split(whereSeparator: { $0 == "," || $0.isNewline }) {
            let tag = part.trimmingCharacters(in: CharacterSet(charactersIn: "# ").union(.whitespaces))
            guard !tag.isEmpty, !out.contains(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) else { continue }
            out.append(known.first { $0.caseInsensitiveCompare(tag) == .orderedSame } ?? tag)
        }
        return out
    }

    /// Every tag in use, most used first.
    static func allTags(_ prompts: [SavedPrompt]) -> [String] {
        var counts: [String: Int] = [:]
        for t in prompts.flatMap(\.tags) { counts[t, default: 0] += 1 }
        return counts.keys.sorted {
            counts[$0]! != counts[$1]! ? counts[$0]! > counts[$1]! : $0.localizedStandardCompare($1) == .orderedAscending
        }
    }

    // MARK: Finding

    /// Pinned first, then by `sort`.
    static func sorted(_ prompts: [SavedPrompt], by sort: PromptSort = .recent) -> [SavedPrompt] {
        prompts.sorted { a, b in
            if a.pinned != b.pinned { return a.pinned }
            switch sort {
            case .recent:
                // One just added counts as recent, so it isn't lost at the end.
                return (a.lastUsed ?? a.createdAt) > (b.lastUsed ?? b.createdAt)
            case .name:
                return a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .created:
                return a.createdAt > b.createdAt
            }
        }
    }

    /// Prompts holding every word of `query`, best match first: the title
    /// counts most, then tags, then the text.
    static func search(_ prompts: [SavedPrompt], _ query: String, sort: PromptSort = .recent) -> [SavedPrompt] {
        let list = sorted(prompts, by: sort)
        let words = fold(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return list }
        return list.enumerated()
            .compactMap { i, p in score(p, words).map { (p, $0, i) } }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.2 < $1.2 }
            .map(\.0)
    }

    private static func score(_ p: SavedPrompt, _ words: [String]) -> Int? {
        let title = fold(p.title), tags = p.tags.map(fold), text = fold(p.text)
        let starts = title.split { !$0.isLetter && !$0.isNumber }
        var total = 0
        for w in words {
            if title.hasPrefix(w) { total += 10 }
            else if starts.contains(where: { $0.hasPrefix(w) }) { total += 8 }
            else if title.contains(w) { total += 5 }
            else if tags.contains(where: { $0.hasPrefix(w) || "#" + $0 == w }) { total += 4 }
            else if text.contains(w) { total += 1 }
            else { return nil }
        }
        return total
    }

    private static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
    }
}

/// The {{blanks}} in a prompt.
enum PromptTemplate {
    static let clipboard = "clipboard"

    enum Piece: Equatable {
        case text(String)
        /// The name inside the braces, and the braces as written.
        case blank(name: String, raw: String)
    }

    /// Letters, digits, spaces, - and _: a code sample like {{ a.b | c }} is
    /// left as the text it is.
    private static let pattern = try! NSRegularExpression(
        pattern: #"\{\{[ \t]*([\p{L}\p{N}](?:[\p{L}\p{N} _-]{0,38}[\p{L}\p{N}])?)[ \t]*\}\}"#)

    static func pieces(_ text: String) -> [Piece] {
        let ns = text as NSString
        var out: [Piece] = []
        var at = 0
        for m in pattern.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            if m.range.location > at {
                out.append(.text(ns.substring(with: NSRange(location: at, length: m.range.location - at))))
            }
            out.append(.blank(name: ns.substring(with: m.range(at: 1)), raw: ns.substring(with: m.range)))
            at = m.range.location + m.range.length
        }
        if at < ns.length { out.append(.text(ns.substring(from: at))) }
        return out
    }

    /// Blanks compare without case: {{Topic}} and {{topic}} are one.
    static func key(_ name: String) -> String { name.lowercased() }

    /// Each blank once, in the order they appear.
    static func blanks(in text: String) -> [String] {
        var seen = Set<String>()
        return pieces(text).compactMap {
            guard case .blank(let name, _) = $0, seen.insert(key(name)).inserted else { return nil }
            return name
        }
    }

    /// Puts `values` (by `key`) in their blanks. A blank without one stays as
    /// written, and braces inside a value are never filled in turn.
    static func fill(_ text: String, _ values: [String: String]) -> String {
        pieces(text).map {
            switch $0 {
            case .text(let s): return s
            case .blank(let name, let raw): return values[key(name)] ?? raw
            }
        }.joined()
    }
}
