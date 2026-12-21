import Foundation

/// A kind of profile: "Work", "Client", "Freelance"… Picking a type when
/// creating a profile fills in its color and note, and profiles are grouped by
/// type in the sidebar.
///
/// Saved in ~/Library/Application Support/claude-profiles/types.json so the
/// CLI sees them too. Work, Personal and Client are written there on first run
/// and can be edited or deleted like any other type.
struct ProfileType: Codable, Identifiable, Hashable {
    var id: String
    var name: String
    var color: String
    var symbol: String
    var note: String

    var profileColor: ProfileColor { ProfileColor.named(color) }

    static func new() -> ProfileType {
        ProfileType(id: UUID().uuidString, name: "", color: ProfileColor.teal.rawValue,
                    symbol: "tag.fill", note: "")
    }

    static let starters: [ProfileType] = [
        ProfileType(id: "work", name: "Work", color: "blue", symbol: "briefcase.fill", note: "Work account"),
        ProfileType(id: "personal", name: "Personal", color: "green", symbol: "person.fill", note: "Your own Claude account"),
        ProfileType(id: "client", name: "Client", color: "purple", symbol: "building.2.fill", note: "One profile per client"),
    ]

    /// Curated SF Symbols for the type picker.
    static let symbols = [
        "briefcase.fill", "building.2.fill", "person.fill", "person.2.fill", "house.fill",
        "graduationcap.fill", "hammer.fill", "wrench.and.screwdriver.fill", "paintbrush.fill", "pencil.and.ruler.fill",
        "chevron.left.forwardslash.chevron.right", "terminal.fill", "server.rack", "cpu.fill", "flask.fill",
        "chart.bar.fill", "dollarsign.circle.fill", "cart.fill", "megaphone.fill", "heart.fill",
        "star.fill", "bolt.fill", "leaf.fill", "globe.americas.fill", "airplane",
        "lock.fill", "shield.fill", "lightbulb.fill", "book.fill", "tag.fill",
    ]
}

enum TypeStore {
    static let file = Paths.toolDir.appendingPathComponent("types.json")

    /// All types. The first read seeds the starter types; after that the file
    /// is the only source, so deleting a starter type keeps it deleted.
    static func all() -> [ProfileType] {
        guard let data = try? Data(contentsOf: file) else {
            try? save(ProfileType.starters)
            return ProfileType.starters
        }
        return (try? JSONDecoder().decode([ProfileType].self, from: data)) ?? []
    }

    static func save(_ types: [ProfileType]) throws {
        try FileManager.default.createDirectory(at: Paths.toolDir, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(types).write(to: file, options: .atomic)
    }

    /// By id, or by name (the CLI's `--type Work`, and profiles tagged by an
    /// earlier build as "org:<Name>").
    static func find(_ query: String?, in types: [ProfileType]? = nil) -> ProfileType? {
        guard var q = query?.trimmingCharacters(in: .whitespaces), !q.isEmpty else { return nil }
        let list = types ?? all()
        if let hit = list.first(where: { $0.id == q }) { return hit }
        if q.hasPrefix("org:") { q = String(q.dropFirst(4)) }
        return list.first { $0.name.caseInsensitiveCompare(q) == .orderedSame }
    }

    static func upsert(_ type: ProfileType) throws {
        let name = type.name.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { throw AppError("Give the type a name.") }
        var list = all()
        if list.contains(where: { $0.id != type.id && $0.name.caseInsensitiveCompare(name) == .orderedSame }) {
            throw AppError("A type called “\(name)” already exists.")
        }
        var t = type
        t.name = name
        if let i = list.firstIndex(where: { $0.id == t.id }) { list[i] = t } else { list.append(t) }
        try save(list)
    }

    static func delete(_ id: String) throws {
        try save(all().filter { $0.id != id })
    }
}
