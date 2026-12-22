import AppKit
import SwiftUI

// Saved prompts: the library in the main window and its editor. Using one
// opens Ask Anywhere with it (see AskBar and PromptPicker).

/// How prompts look wherever they appear.
enum PromptStyle {
    private static let colors: [ProfileColor] = ["blue", "purple", "teal", "pink", "green", "amber", "indigo", "coral", "cyan", "magenta"]
        .map { ProfileColor.named($0) }

    /// A tag's color comes from its name, so it's the same everywhere and
    /// there's nothing to set up.
    static func color(_ tag: String) -> Color {
        let sum = tag.lowercased().unicodeScalars.reduce(UInt32(5381)) { $0 &* 33 &+ $1.value }
        return colors[Int(sum % UInt32(colors.count))].swatch
    }

    static func symbol(_ prompt: SavedPrompt) -> String {
        prompt.mode.flatMap(AskMode.init)?.symbol ?? "text.quote"
    }

    /// The text with its blanks marked: filled ones show their value, the
    /// current one stands out.
    static func highlighted(_ text: String, values: [String: String] = [:], current: String? = nil) -> AttributedString {
        PromptTemplate.pieces(text).reduce(into: AttributedString()) { out, piece in
            switch piece {
            case .text(let s):
                out += AttributedString(s)
            case .blank(let name, _):
                let value = values[PromptTemplate.key(name)]
                let isCurrent = current.map { PromptTemplate.key($0) == PromptTemplate.key(name) } ?? false
                // Thin spaces keep the tint off the letters around it.
                var s = AttributedString(value ?? "\u{2009}\(name)\u{2009}")
                s.foregroundColor = .accentColor
                if value == nil || isCurrent { s.backgroundColor = Color.accentColor.opacity(isCurrent ? 0.28 : 0.13) }
                out += s
            }
        }
    }
}

/// The prompt's symbol in its first tag's color.
struct PromptGlyph: View {
    let prompt: SavedPrompt
    var size: CGFloat = 28

    var body: some View {
        let tint = prompt.tags.first.map(PromptStyle.color) ?? Color(nsColor: .systemGray)
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [tint, tint.opacity(0.78)], startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(Image(systemName: PromptStyle.symbol(prompt))
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white))
            .accessibilityHidden(true)
    }
}

/// A small square icon button that lights up under the pointer.
struct PromptIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 26, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(hovering ? 0.1 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

/// Starting points for the empty screen.
enum PromptIdeas {
    static let all: [SavedPrompt] = [
        SavedPrompt(title: "Review my changes",
                    text: "Review the uncommitted changes in this project. Look for bugs, missed edge cases and anything that doesn't match the code around it. List what to fix, most important first.",
                    tags: ["Code"], mode: AskMode.code.rawValue),
        SavedPrompt(title: "Reply to a message",
                    text: "Write a reply to the message below. Tone: {{tone}}. Keep it short.\n\n{{clipboard}}",
                    tags: ["Writing"], mode: AskMode.chat.rawValue),
        SavedPrompt(title: "Explain it simply",
                    text: "Explain {{topic}} in plain words, with one everyday example. Then list the three things people most often get wrong about it.",
                    tags: ["Learning"], mode: AskMode.chat.rawValue),
    ]
}

struct PromptsView: View {
    @EnvironmentObject private var store: ProfileStore
    @AppStorage("promptSort") private var sort = PromptSort.recent
    @State private var search = ""
    @State private var tag: String?
    @State private var editing: SavedPrompt?
    @State private var deleting: SavedPrompt?

    private let columns = [GridItem(.adaptive(minimum: 260, maximum: 420), spacing: 14)]

    private var visible: [SavedPrompt] {
        PromptLibrary.search(store.prompts.filter { p in tag.map(p.tags.contains) ?? true }, search, sort: sort)
    }

    var body: some View {
        let items = visible
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(items.count)
                if store.prompts.isEmpty {
                    empty
                } else {
                    filters
                    if items.isEmpty {
                        EmptyState(symbol: "magnifyingglass", title: "No matches",
                                   message: "No saved prompt matches “\(search)”\(tag.map { " in \($0)" } ?? "").") { EmptyView() }
                    } else if searching {
                        grid(items)   // best match first, pinned or not
                    } else {
                        section("Pinned", items.filter(\.pinned))
                        section(items.contains(where: \.pinned) ? "Everything else" : nil, items.filter { !$0.pinned })
                    }
                }
            }
            .padding(24)
            .animation(.spring(response: 0.3, dampingFraction: 0.85), value: items.map(\.id))
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .searchable(text: $search, placement: .toolbar, prompt: "Search prompts")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Menu {
                    Picker("Sort By", selection: $sort) {
                        ForEach(PromptSort.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .help("Sort")
                Button(action: new) { Label("New Prompt", systemImage: "plus") }
                    .help("Save a prompt (⌥⌘N)")
            }
        }
        .sheet(item: $editing) { p in
            PromptEditor(prompt: p, isNew: !store.prompts.contains { $0.id == p.id }).environmentObject(store)
        }
        .alert("Delete “\(deleting?.title ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }),
               presenting: deleting) { p in
            Button("Delete", role: .destructive) { store.deletePrompt(p) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("This can't be undone.")
        }
        .onAppear { takeDraft(store.promptDraft) }
        .onChange(of: store.promptDraft) { takeDraft($0) }
        .onChange(of: store.prompts) { prompts in
            if let tag, !prompts.contains(where: { $0.tags.contains(tag) }) { self.tag = nil }
        }
    }

    private func takeDraft(_ draft: SavedPrompt?) {
        guard let draft else { return }
        editing = draft
        store.promptDraft = nil
    }

    /// A new prompt starts with the tag you're looking at.
    private func new() { editing = SavedPrompt(title: "", text: "", tags: tag.map { [$0] } ?? []) }

    private func header(_ shown: Int) -> some View {
        let total = store.prompts.count
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Prompts").font(.system(size: 24, weight: .bold))
            Text(total == 0 ? "Save what you ask often" : shown == total ? "\(total) saved" : "\(shown) of \(total)")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            if total > 0, let key = store.shortcuts.combo(for: .prompts)?.display {
                HStack(spacing: 5) {
                    Text(key)
                        .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.12)))
                    Text("from any app")
                }
                .font(.system(size: 11)).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var filters: some View {
        let tags = PromptLibrary.allTags(store.prompts)
        if !tags.isEmpty {
            FlowLayout(spacing: 6) {
                TagChip(title: "All", tint: .accentColor, selected: tag == nil) { tag = nil }
                ForEach(tags, id: \.self) { t in
                    TagChip(title: t, tint: PromptStyle.color(t), selected: tag == t) { tag = tag == t ? nil : t }
                }
            }
        }
    }

    @ViewBuilder
    private func section(_ title: String?, _ items: [SavedPrompt]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                if let title { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
                grid(items)
            }
        }
    }

    private func grid(_ items: [SavedPrompt]) -> some View {
        LazyVGrid(columns: columns, spacing: 14) {
            ForEach(items) { p in
                PromptCard(prompt: p, edit: { editing = p }, delete: { deleting = p })
            }
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "bookmark")
                .font(.system(size: 42, weight: .light)).foregroundStyle(.tertiary)
            Text("Stop typing the same thing twice").font(.title3.weight(.semibold))
            Text("Save the prompts you use again and again, then send one to any account in a couple of keystrokes. Put {{topic}} where something changes, and you're asked for it each time.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            HStack(spacing: 8) {
                ForEach(PromptIdeas.all, id: \.title) { idea in
                    Button {
                        var p = idea
                        p.id = UUID().uuidString
                        editing = p
                    } label: {
                        HStack(spacing: 9) {
                            PromptGlyph(prompt: idea, size: 26)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(idea.title).font(.system(size: 12, weight: .semibold))
                                Text(idea.tags[0]).font(.system(size: 11)).foregroundStyle(.secondary)
                            }
                            .lineLimit(1)
                        }
                        .padding(10)
                        .frame(width: 186, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Button(action: new) { Label("New Prompt", systemImage: "plus") }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
        .frame(maxWidth: .infinity, minHeight: 380)
    }
}

/// A tag you can press: a filter in the library, a suggestion in the editor.
struct TagChip: View {
    let title: String
    let tint: Color
    var selected = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: selected ? .semibold : .medium))
                .lineLimit(1)
                .padding(.horizontal, 10).padding(.vertical, 4)
                .foregroundStyle(selected ? tint : .secondary)
                .background(Capsule().fill(selected ? tint.opacity(0.16) : Color.primary.opacity(hovering ? 0.1 : 0.05)))
                .overlay(Capsule().strokeBorder(selected ? tint.opacity(0.5) : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct PromptCard: View {
    @EnvironmentObject private var store: ProfileStore
    let prompt: SavedPrompt
    let edit: () -> Void
    let delete: () -> Void
    @State private var hovering = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                PromptGlyph(prompt: prompt)
                Text(prompt.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                if hovering || prompt.pinned {
                    PromptIconButton(symbol: prompt.pinned ? "pin.fill" : "pin", help: prompt.pinned ? "Unpin" : "Pin to the top") {
                        store.togglePin(prompt)
                    }
                }
            }
            .frame(height: 28)
            Text(PromptStyle.highlighted(prompt.text))
                .font(.system(size: 12))
                .lineSpacing(2)
                .foregroundStyle(.secondary)
                .lineLimit(4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: 6) {
                if hovering { buttons } else { details }
            }
            .frame(height: 24)
        }
        .padding(14)
        .frame(height: 172)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color(nsColor: .separatorColor).opacity(hovering ? 1 : 0.6)))
        .shadow(color: .black.opacity(hovering ? 0.1 : 0), radius: 8, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onHover { hovering = $0 }
        .onTapGesture(perform: use)
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction(named: "Use", use)
        .accessibilityAction(named: "Copy", copy)
        .accessibilityAction(named: "Edit", edit)
        .accessibilityAction(named: "Delete", delete)
    }

    private func use() { AskBar.shared.show(using: prompt) }

    private func copy() {
        store.copyPrompt(prompt)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.4) { copied = false }
    }

    @ViewBuilder
    private var details: some View {
        ForEach(prompt.tags.prefix(2), id: \.self) { t in
            Text(t)
                .font(.system(size: 11, weight: .semibold))
                .lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .foregroundStyle(PromptStyle.color(t))
                .background(Capsule().fill(PromptStyle.color(t).opacity(0.14)))
        }
        if prompt.tags.count > 2 {
            Text("+\(prompt.tags.count - 2)").font(.system(size: 11)).foregroundStyle(.secondary)
        }
        Spacer(minLength: 4)
        Text(prompt.useCount == 0 ? "Not used yet" : RelativeTime.lastUsed(prompt.lastUsed))
            .font(.system(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
    }

    @ViewBuilder
    private var buttons: some View {
        PromptIconButton(symbol: copied ? "checkmark" : "doc.on.doc", help: copied ? "Copied" : "Copy", action: copy)
        PromptIconButton(symbol: "pencil", help: "Edit", action: edit)
        Menu { menu } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More")
        Spacer(minLength: 4)
        Button("Use", action: use)
            .buttonStyle(.borderedProminent).controlSize(.small)
            .help("Open it in Ask Claude, ready to send")
    }

    @ViewBuilder
    private var menu: some View {
        Button("Use", action: use)
        Button("Copy", action: copy)
        Button(prompt.pinned ? "Unpin" : "Pin to Top") { store.togglePin(prompt) }
        Divider()
        Button("Edit…", action: edit)
        Button("Duplicate") {
            store.savePrompt(SavedPrompt(title: prompt.title + " copy", text: prompt.text, tags: prompt.tags, mode: prompt.mode))
        }
        Button("Schedule…") {
            let draft = store.newScheduleDraft(prompt: prompt.text)
            store.showWindow(.schedules)
            store.scheduleDraft = draft
        }
        Divider()
        Button("Delete…", role: .destructive, action: delete)
    }
}

struct PromptEditor: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @State var prompt: SavedPrompt
    let isNew: Bool
    @State private var tagField = ""
    @FocusState private var focus: Field?

    private enum Field { case title, text }

    private var text: String { prompt.text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var known: [String] { PromptLibrary.allTags(store.prompts) }
    private var tags: [String] { PromptLibrary.tags(from: tagField, known: known) }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "bookmark").font(.system(size: 20)).foregroundStyle(Color.accentColor)
                Text(isNew ? "New Prompt" : "Edit Prompt").font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 10)
            Form {
                Section {
                    TextField("Name", text: $prompt.title, prompt: Text(text.isEmpty ? "Review my changes" : PromptLibrary.title(for: text)))
                        .focused($focus, equals: .title)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Prompt").font(.system(size: 12)).foregroundStyle(.secondary)
                        TextEditor(text: $prompt.text)
                            .font(.system(size: 13))
                            .focused($focus, equals: .text)
                            .frame(height: 170)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .separatorColor)))
                            .accessibilityLabel("Prompt")
                        blanks
                    }
                }
                Section {
                    TextField("Tags", text: $tagField, prompt: Text("Code, Email"))
                    let more = known.filter { t in !tags.contains(t) }.prefix(8)
                    if !more.isEmpty {
                        FlowLayout(spacing: 6) {
                            ForEach(Array(more), id: \.self) { t in
                                TagChip(title: "+ " + t, tint: PromptStyle.color(t)) { tagField = (tags + [t]).joined(separator: ", ") }
                            }
                        }
                    }
                    Picker("Opens as", selection: $prompt.mode) {
                        Text("Any").tag(String?.none)
                        ForEach(AskMode.allCases) { Text($0.title).tag(String?.some($0.rawValue)) }
                    }
                    .pickerStyle(.segmented)
                    Toggle("Pin to the top", isOn: $prompt.pinned)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                if text.count > AskLink.maxPrompt {
                    Label("Claude takes the first \(AskLink.maxPrompt.formatted()) characters; this has \(text.count.formatted()).",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.system(size: 12)).foregroundStyle(.orange)
                }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(text.isEmpty)
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 580, height: 600)
        .onAppear {
            tagField = prompt.tags.joined(separator: ", ")
            focus = prompt.text.isEmpty ? .text : .title
        }
        // Escape cancels from any field (see ScheduleEditor).
        .onExitCommand { dismiss() }
    }

    /// What will be asked for, or how to ask for something.
    @ViewBuilder
    private var blanks: some View {
        let names = PromptTemplate.blanks(in: prompt.text)
        if names.isEmpty {
            Text("Write {{topic}} for a part that changes: you're asked for it each time. {{clipboard}} adds what you copied last.")
                .font(.system(size: 11.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            FlowLayout(spacing: 6) {
                ForEach(names, id: \.self) { name in
                    let auto = PromptTemplate.key(name) == PromptTemplate.clipboard
                    Label(auto ? "Fills in what you copied" : "Asks for \(name)", systemImage: auto ? "doc.on.clipboard" : "character.cursor.ibeam")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(Color.accentColor)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.accentColor.opacity(0.12)))
                }
            }
        }
    }

    private func save() {
        var p = prompt
        p.text = text
        p.title = p.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if p.title.isEmpty { p.title = PromptLibrary.title(for: text) }
        p.tags = tags
        p.updatedAt = Date()
        if isNew { p.createdAt = Date() }
        store.savePrompt(p)
        dismiss()
    }
}
