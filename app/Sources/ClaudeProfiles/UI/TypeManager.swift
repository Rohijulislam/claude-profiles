import SwiftUI

/// Lists profile types to add, edit and delete. Used as a sheet and as a
/// Settings tab.
struct TypeManagerView: View {
    @EnvironmentObject private var store: ProfileStore
    @State private var editing: ProfileType?
    @State private var editingIsNew = false
    @State private var deleting: ProfileType?

    var body: some View {
        VStack(spacing: 0) {
            List {
                ForEach(store.types) { t in
                    row(t)
                }
            }
            .listStyle(.inset(alternatesRowBackgrounds: false))
            Divider()
            HStack {
                Button {
                    editingIsNew = true
                    editing = .new()
                } label: {
                    Label("New Type", systemImage: "plus")
                }
                Spacer()
                Text("Types fill in a profile's color and note, and group profiles in the sidebar.")
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
            .padding(12)
        }
        .sheet(item: $editing) { t in
            TypeEditor(type: t, isNew: editingIsNew) { store.saveType($0) }
                .environmentObject(store)
        }
        .alert("Delete the type “\(deleting?.name ?? "")”?",
               isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { t in
            Button("Delete", role: .destructive) { store.deleteType(t) }
            Button("Cancel", role: .cancel) {}
        } message: { t in
            let n = store.count(of: t)
            Text(n == 0 ? "No profiles use it." : "\(n) profile\(n == 1 ? "" : "s") keep their data and color, and move to “No Type”.")
        }
    }

    private func row(_ t: ProfileType) -> some View {
        HStack(spacing: 12) {
            TypeGlyph(symbol: t.symbol, color: t.profileColor, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.name).font(.system(size: 13, weight: .semibold))
                Text(t.note.isEmpty ? "No default note" : t.note)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            let n = store.count(of: t)
            Text("\(n) profile\(n == 1 ? "" : "s")")
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
            HStack(spacing: 2) {
                    Button {
                        editingIsNew = false
                        editing = t
                    } label: { Image(systemName: "pencil") }
                    .help("Edit")
                    Button {
                        deleting = t
                    } label: { Image(systemName: "trash") }
                    .help("Delete")
                }
            .buttonStyle(.borderless)
            .frame(width: 52)
        }
        .padding(.vertical, 5)
        .contextMenu {
            Button("Edit…") { editingIsNew = false; editing = t }
            Button("Delete…", role: .destructive) { deleting = t }
        }
    }
}

struct TypeManagerSheet: View {
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Profile Types").font(.system(size: 18, weight: .bold))
                    Text("Group profiles and give new ones a color and note in one click.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(18)
            Divider()
            TypeManagerView()
        }
        .frame(width: 560, height: 440)
    }
}

/// Create or edit one type.
struct TypeEditor: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var store: ProfileStore
    @State var type: ProfileType
    let isNew: Bool
    let onSave: (ProfileType) -> Void

    init(type: ProfileType, isNew: Bool, onSave: @escaping (ProfileType) -> Void) {
        _type = State(initialValue: type)
        self.isNew = isNew
        self.onSave = onSave
    }

    private var color: Binding<ProfileColor> {
        Binding(get: { type.profileColor }, set: { type.color = $0.rawValue })
    }

    private var duplicate: Bool {
        let n = type.name.trimmingCharacters(in: .whitespaces)
        return store.types.contains { $0.id != type.id && $0.name.caseInsensitiveCompare(n) == .orderedSame }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 14) {
                TypeGlyph(symbol: type.symbol, color: type.profileColor, size: 52)
                VStack(alignment: .leading, spacing: 3) {
                    Text(isNew ? "New Type" : "Edit Type")
                        .font(.system(size: 11, weight: .semibold))
                        .textCase(.uppercase)
                        .foregroundStyle(.secondary)
                    Text(type.name.isEmpty ? "Untitled" : type.name)
                        .font(.system(size: 20, weight: .bold))
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Name").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                TextField("", text: $type.name, prompt: Text("Freelance, Research, Agency…"))
                    .textFieldStyle(.roundedBorder)
                if duplicate {
                    Text("A type with this name already exists.").font(.system(size: 11)).foregroundStyle(.red)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("Default note").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                TextField("", text: $type.note, prompt: Text("Filled in for new profiles of this type"))
                    .textFieldStyle(.roundedBorder)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Color").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                ColorRow(color: color)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Symbol").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                SymbolGrid(symbol: $type.symbol, tint: type.profileColor)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? "Add Type" : "Save") {
                    onSave(type)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .tint(type.profileColor.swatch)
                .disabled(type.name.trimmingCharacters(in: .whitespaces).isEmpty || duplicate)
            }
        }
        .padding(22)
        .frame(width: 400)
    }
}
