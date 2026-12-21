import Foundation

/// The order you arrange profiles in (drag in the grid). It drives the
/// window, the menu bar, ⌘1–9 and ⌃⌥1–9. Profiles you never placed keep
/// their default position (Default first, then by name) after the placed ones.
enum ProfileOrder {
    static let key = "profileOrder"

    static var ids: [String] {
        UserDefaults.standard.stringArray(forKey: key) ?? []
    }

    static func save(_ ids: [String]) {
        UserDefaults.standard.set(ids, forKey: key)
    }

    static func reset() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    static func apply(_ profiles: [Profile], order: [String] = ids) -> [Profile] {
        guard !order.isEmpty else { return profiles }
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let placed = profiles.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        return placed + profiles.filter { rank[$0.id] == nil }
    }

    /// `visible` reordered (a filtered view) written back into the full order:
    /// the visible profiles take the slots they held, hidden ones stay put.
    static func merge(_ visible: [String], into full: [String]) -> [String] {
        let shown = Set(visible)
        var next = visible.makeIterator()
        return full.map { shown.contains($0) ? (next.next() ?? $0) : $0 }
    }

    /// `ids` with `moving` placed where `target` is.
    static func move(_ moving: String, to target: String, in ids: [String]) -> [String] {
        guard moving != target, let from = ids.firstIndex(of: moving), let to = ids.firstIndex(of: target) else { return ids }
        var out = ids
        out.remove(at: from)
        out.insert(moving, at: to)
        return out
    }
}
