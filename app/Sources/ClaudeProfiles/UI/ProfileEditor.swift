import SwiftUI

/// Sheet for a new profile or for editing one.
struct ProfileEditor: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss
    let mode: EditorMode

    @State private var name = ""
    @State private var note = ""
    @State private var color = ProfileColor.blue
    @State private var typeID: String?
    @State private var newType: ProfileType?
    /// Profile whose settings the new one starts with; nil = Claude's defaults.
    @State private var copySource: String?
    @State private var claudeCode = ClaudeCodeHome.shared
    @AppStorage("openAfterCreate") private var openAfterCreate = true
    @FocusState private var nameFocused: Bool

    private var isNew: Bool { if case .create = mode { return true } else { return false } }
    private var slug: String { ProfileService.slugify(name) }
    private var selectedType: ProfileType? { store.types.first { $0.id == typeID } }
    private var pickableTypes: [ProfileType] { store.types }

    private var problem: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return nil }
        if slug.isEmpty { return "Use at least one letter or number." }
        guard isNew else { return nil }
        if slug.caseInsensitiveCompare("default") == .orderedSame { return "“Default” is reserved." }
        if store.profiles.contains(where: { !$0.isDefault && $0.slug.caseInsensitiveCompare(slug) == .orderedSame }) {
            return "A profile with this name already exists."
        }
        return nil
    }

    private var adopts: Bool {
        isNew && store.unmanaged.contains { $0.caseInsensitiveCompare(slug) == .orderedSame }
    }

    private var canSave: Bool {
        !slug.isEmpty && problem == nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            preview
                .padding(22)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(LinearGradient(colors: [color.swatch.opacity(0.22), color.swatch.opacity(0.03)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing))
            Divider()
            VStack(alignment: .leading, spacing: 18) {
                field("Type") {
                    FlowLayout(spacing: 6) {
                        chip(title: "None", symbol: "circle.dashed", tint: .secondary, selected: typeID == nil) {
                            choose(nil)
                        }
                        ForEach(pickableTypes) { t in
                            chip(title: t.name, symbol: t.symbol, tint: t.profileColor.swatch, selected: typeID == t.id) {
                                choose(t)
                            }
                        }
                        chip(title: "New Type…", symbol: "plus", tint: .accentColor, selected: false) {
                            newType = .new()
                        }
                    }
                }
                field("Name") {
                    TextField("", text: $name, prompt: Text(selectedType.map { "\($0.name) – Acme" } ?? "Work, Personal, Client Acme…"))
                        .textFieldStyle(.roundedBorder)
                        .focused($nameFocused)
                        .onSubmit { if canSave { save() } }
                }
                field("Note") {
                    TextField("", text: $note, prompt: Text("Account email or what it's for"))
                        .textFieldStyle(.roundedBorder)
                }
                field("Color") {
                    ColorRow(color: $color)
                }
                if isNew && !adopts {
                    field("Start") { startFrom }
                }
                if !isDefaultProfile {
                    field("Claude Code") { codeHome }
                }
                hint
            }
            .padding(22)
            Divider()
            HStack {
                if !isNew, case .edit(let p) = mode {
                    Text(p.dataDir.lastPathComponent)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.tertiary)
                }
                if isNew {
                    Toggle("Open it now to sign in", isOn: $openAfterCreate)
                        .toggleStyle(.checkbox)
                        .font(.system(size: 12))
                }
                Spacer()
                Button("Cancel") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isNew ? (adopts ? "Adopt" : openAfterCreate ? "Create & Open" : "Create Profile") : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .tint(color.swatch)
                    .disabled(!canSave)
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
        }
        .frame(width: 520)
        .onAppear {
            load()
            DispatchQueue.main.async { nameFocused = true }
        }
        .sheet(item: $newType) { t in
            TypeEditor(type: t, isNew: true) { saved in
                store.saveType(saved)
                choose(saved)
            }
            .environmentObject(store)
        }
    }

    private var isDefaultProfile: Bool { if case .edit(let p) = mode { return p.isDefault } else { return false } }

    private var codeHome: some View {
        VStack(alignment: .leading, spacing: 5) {
            Picker("", selection: $claudeCode) {
                ForEach(ClaudeCodeHome.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            Text(claudeCode.detail)
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if case .edit(let p) = mode, p.claudeCode != claudeCode {
                Label(store.isRunning(p) ? "Takes effect when \(p.displayName) next opens. Sessions made with the other setting won't show."
                                         : "Sessions made with the other setting won't show.",
                      systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11)).foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var startFrom: some View {
        VStack(alignment: .leading, spacing: 6) {
            Picker("Start from", selection: $copySource) {
                Label("Fresh: Claude's default settings", systemImage: "sparkles").tag(String?.none)
                Divider()
                ForEach(store.profiles) { p in
                    Label {
                        Text("Copy settings from \(p.displayName)")
                    } icon: {
                        Image(nsImage: IconFactory.menuIcon(for: p.color))
                    }
                    .tag(Optional(p.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
            .fixedSize()
            if let id = copySource, let source = store.profiles.first(where: { $0.id == id }) {
                Text(SettingsCopy.summary(from: source))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Label("Sign-in, chats and history are never copied.", systemImage: "lock.fill")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var preview: some View {
        HStack(spacing: 16) {
            ProfileIcon(color: color, size: 64)
            VStack(alignment: .leading, spacing: 4) {
                Text(isNew ? "New Profile" : "Edit Profile")
                    .font(.system(size: 11, weight: .semibold))
                    .textCase(.uppercase)
                    .foregroundStyle(.secondary)
                Text(name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled" : name)
                    .font(.system(size: 20, weight: .bold))
                    .lineLimit(1)
                if let t = selectedType { TypeBadge(type: t) }
            }
        }
    }

    @ViewBuilder
    private var hint: some View {
        Group {
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle.fill").foregroundStyle(.red)
            } else if adopts {
                Label("The existing folder \(Paths.dataPrefix)\(slug) becomes this profile. Its login and chats are kept.",
                      systemImage: "tray.and.arrow.down.fill")
            } else if isNew && !slug.isEmpty {
                Label("Its own login, chats, settings and Claude Code config. Opens from Spotlight as “\(AppInfo.launcherPrefix) \(name.trimmingCharacters(in: .whitespaces))”.",
                      systemImage: "lock.shield")
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func field<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 14) {
            Text(label)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 48, alignment: .trailing)
            content()
        }
    }

    private func chip(title: String, symbol: String, tint: Color, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                Text(title).font(.system(size: 12, weight: .medium))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .foregroundStyle(selected ? Color.white : tint)
            .background(Capsule().fill(selected ? tint : tint.opacity(0.12)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .animation(.easeOut(duration: 0.12), value: selected)
    }

    private func choose(_ t: ProfileType?) {
        let previousNote = selectedType?.note ?? ""
        typeID = t?.id
        guard let t else { return }
        color = t.profileColor
        if note.isEmpty || note == previousNote { note = t.note }
        if isNew && name.trimmingCharacters(in: .whitespaces).isEmpty
            && !store.profiles.contains(where: { $0.slug.caseInsensitiveCompare(ProfileService.slugify(t.name)) == .orderedSame }) {
            name = t.name
        }
    }

    private func load() {
        switch mode {
        case .create(let t):
            if let t {
                choose(t)
            } else {
                // A fresh color per profile so they're told apart in the Dock.
                let used = Set(store.profiles.map(\.color))
                color = ProfileColor.palette.first { !used.contains($0) } ?? .blue
            }
        case .edit(let p):
            name = p.displayName
            note = p.note
            color = p.color
            claudeCode = p.claudeCode
            typeID = store.type(of: p)?.id
        }
    }

    private func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        let o = note.trimmingCharacters(in: .whitespaces)
        switch mode {
        case .create:
            let source = copySource.flatMap { id in store.profiles.first { $0.id == id } }
            store.create(name: n, color: color, note: o, typeID: typeID,
                         copyFrom: adopts ? nil : source, open: openAfterCreate, claudeCode: claudeCode)
        case .edit(let p):
            store.update(p, name: n, color: color, note: o, typeID: typeID)
            if !p.isDefault && p.claudeCode != claudeCode { store.setClaudeCode(p, claudeCode) }
        }
        dismiss()
    }
}
