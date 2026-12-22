import AppKit
import SwiftUI

// Ask Anywhere's two saved-prompt stages: the list to choose from, and
// filling in a prompt's blanks with the result shown as you type.

struct PromptPicker: View {
    @ObservedObject var model: AskModel
    @EnvironmentObject private var store: ProfileStore
    let manage: () -> Void

    var body: some View {
        let picks = model.picks
        VStack(spacing: 0) {
            Divider()
            if picks.isEmpty {
                empty
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(picks.enumerated()), id: \.element.id) { i, p in
                                PromptRow(prompt: p, index: i, selected: i == model.pickIndex)
                                    .id(p.id)
                                    .onTapGesture { model.use(p) }
                                    .onHover { if $0 { model.pickIndex = i } }
                                    .accessibilityElement(children: .combine)
                                    .accessibilityAddTraits(i == model.pickIndex ? [.isButton, .isSelected] : .isButton)
                                    .accessibilityAction { model.use(p) }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: model.pickIndex) { i in
                        if picks.indices.contains(i) { proxy.scrollTo(picks[i].id) }
                    }
                }
            }
            Divider()
            HStack(spacing: 14) {
                KeyHint("↑↓", "move")
                KeyHint("↩", "use")
                KeyHint("⌘C", "copy")
                KeyHint("⌘1–9", "jump")
                KeyHint("esc", model.origin == .shortcut ? "close" : "back")
                Spacer()
                Button("Manage Prompts…", action: manage)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
            }
            .font(.system(size: 10.5))
            .padding(.horizontal, 16)
            .frame(height: 30)
        }
    }

    private var empty: some View {
        VStack(spacing: 6) {
            Image(systemName: store.prompts.isEmpty ? "bookmark" : "questionmark.circle")
                .font(.system(size: 26)).foregroundStyle(.tertiary)
            Text(store.prompts.isEmpty ? "No saved prompts yet" : "No saved prompt matches “\(model.search)”")
                .foregroundStyle(.secondary)
            if store.prompts.isEmpty {
                Text("Type something you ask often, then press ⌘D to keep it.")
                    .font(.system(size: 12)).foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

private struct PromptRow: View {
    let prompt: SavedPrompt
    let index: Int
    let selected: Bool

    var body: some View {
        HStack(spacing: 12) {
            PromptGlyph(prompt: prompt, size: 30)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(prompt.title).font(.system(size: 13.5, weight: .semibold))
                    if prompt.pinned {
                        Image(systemName: "pin.fill").font(.system(size: 9)).opacity(0.6)
                            .accessibilityLabel("Pinned")
                    }
                }
                Text(prompt.text.split(whereSeparator: \.isNewline).joined(separator: " "))
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : .secondary)
            }
            .lineLimit(1)
            Spacer(minLength: 8)
            if let tag = prompt.tags.first {
                Text(tag)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .foregroundStyle(selected ? Color.white : PromptStyle.color(tag))
                    .background(Capsule().fill(selected ? Color.white.opacity(0.22) : PromptStyle.color(tag).opacity(0.14)))
            }
            if index < 9 {
                Text("⌘\(index + 1)")
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(selected ? Color.white.opacity(0.8) : Color.secondary.opacity(0.7))
                    .frame(width: 28, alignment: .trailing)
            }
        }
        .foregroundStyle(selected ? Color.white : Color.primary)
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(selected ? Color.accentColor : .clear))
        .contentShape(Rectangle())
    }
}

struct PromptFiller: View {
    @ObservedObject var model: AskModel

    /// The answers so far, with the one being typed.
    private var values: [String: String] {
        var v = model.values
        if let blank = model.blank { v[PromptTemplate.key(blank)] = model.answer.isEmpty ? nil : model.answer }
        return v
    }

    var body: some View {
        VStack(spacing: 0) {
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text(model.filling?.title ?? "").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                        Spacer()
                        if model.blanks.count > 1 { steps }
                    }
                    Text(PromptStyle.highlighted(model.filling?.text ?? "", values: values, current: model.blank))
                        .font(.system(size: 13.5))
                        .lineSpacing(3)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            Divider()
            HStack(spacing: 14) {
                KeyHint("↩", model.blankIndex + 1 < model.blanks.count ? "next" : "done")
                if model.blanks.count > 1 { KeyHint("⇧⇥", "back") }
                KeyHint("⇧↩", "new line")
                KeyHint("esc", "skip the rest")
                Spacer()
            }
            .font(.system(size: 10.5))
            .padding(.horizontal, 16)
            .frame(height: 30)
        }
    }

    private var steps: some View {
        HStack(spacing: 5) {
            ForEach(model.blanks.indices, id: \.self) { i in
                Capsule()
                    .fill(i <= model.blankIndex ? Color.accentColor : Color.secondary.opacity(0.25))
                    .frame(width: i == model.blankIndex ? 16 : 6, height: 6)
            }
        }
        .animation(.easeOut(duration: 0.15), value: model.blankIndex)
        .accessibilityElement()
        .accessibilityLabel("Blank \(model.blankIndex + 1) of \(model.blanks.count)")
    }
}
