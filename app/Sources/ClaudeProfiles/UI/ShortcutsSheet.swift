import AppKit
import SwiftUI

/// ⌘/: every shortcut in one place, with the keys you actually have set.
struct ShortcutsSheet: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss

    private struct Item: Identifiable {
        var id: String { keys + label }
        let keys: String
        let label: String
    }

    private var anywhere: [Item] {
        var out = ShortcutAction.globals.compactMap { a in
            store.shortcuts.combo(for: a).map { Item(keys: $0.display, label: a.title) }
        }
        for p in store.profiles {
            if let key = store.globalShortcut(of: p) { out.append(Item(keys: key, label: "Open \(p.displayName)")) }
        }
        return out
    }

    private let window: [Item] = [
        Item(keys: "⌘N", label: "New profile"),
        Item(keys: "⌥⌘N", label: "New saved prompt"),
        Item(keys: "⌘K", label: "Quick Switch"),
        Item(keys: "⌘L", label: "Ask Claude"),
        Item(keys: "⌘F", label: "Search"),
        Item(keys: "← → ↑ ↓", label: "Select a profile"),
        Item(keys: "↩", label: "Open or bring forward"),
        Item(keys: "Space", label: "Details"),
        Item(keys: "⌘I", label: "Details"),
        Item(keys: "⌘E", label: "Edit"),
        Item(keys: "⌘↩", label: "New chat in selected"),
        Item(keys: "⌥⌘↩", label: "New Code session in selected"),
        Item(keys: "⌥⌘Q", label: "Quit selected profile"),
        Item(keys: "⌘1–9", label: "Open profile by position"),
        Item(keys: "esc", label: "Clear selection"),
    ]

    private let navigation: [Item] = [
        Item(keys: "⇧⌘I", label: "Inbox"),
        Item(keys: "⇧⌘S", label: "Schedules"),
        Item(keys: "⇧⌘P", label: "Prompts"),
        Item(keys: "⌘0", label: "All profiles"),
        Item(keys: "⇧⌘R", label: "Running"),
        Item(keys: "⇧⌘A", label: "Activity"),
        Item(keys: "⇧⌘G", label: "Git Identity"),
        Item(keys: "⌃⌘1", label: "Show as grid"),
        Item(keys: "⌃⌘2", label: "Show as list"),
        Item(keys: "⇧⌘T", label: "Manage types"),
        Item(keys: "⌘,", label: "Settings"),
        Item(keys: "⌘/", label: "This list"),
    ]

    private let switcher: [Item] = [
        Item(keys: "↑ ↓", label: "Move"),
        Item(keys: "↩", label: "Open"),
        Item(keys: "⌘↩", label: "New chat there"),
        Item(keys: "⌥↩", label: "New Code session there"),
        Item(keys: "⌘1–9", label: "Jump to result"),
        Item(keys: "esc", label: "Close"),
    ]

    private let ask: [Item] = [
        Item(keys: "/", label: "Saved prompts (in an empty box)"),
        Item(keys: "⌘P", label: "Add a saved prompt to your text"),
        Item(keys: "⌘D", label: "Save what you typed"),
        Item(keys: "⌘S", label: "Schedule it"),
        Item(keys: "⇥", label: "Next account"),
        Item(keys: "⌘1–3", label: "Chat, Code or Cowork"),
    ]

    private let picker: [Item] = [
        Item(keys: "↑ ↓", label: "Choose profile"),
        Item(keys: "↩", label: "Open the link there"),
        Item(keys: "1–9", label: "Pick by number"),
        Item(keys: "esc", label: "Cancel"),
    ]

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Keyboard Shortcuts").font(.system(size: 20, weight: .bold))
                    Text("The ones marked anywhere work from any app.").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                Spacer()
                customizeButton
            }
            .padding(20)
            Divider()
            ScrollView {
                HStack(alignment: .top, spacing: 18) {
                    VStack(alignment: .leading, spacing: 18) {
                        group("Anywhere on your Mac", symbol: "globe", anywhere, empty: "All off. Turn some on in Settings › Keyboard.")
                        group("Ask Claude", symbol: "sparkles", ask)
                        group("Quick Switch", symbol: "bolt.horizontal.circle", switcher)
                        group("Sign-in picker", symbol: "key", picker)
                    }
                    VStack(alignment: .leading, spacing: 18) {
                        group("In the window", symbol: "macwindow", window)
                        group("Go to", symbol: "sidebar.left", navigation)
                    }
                }
                .padding(20)
            }
            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 720, height: 600)
    }

    private func group(_ title: String, symbol: String, _ items: [Item], empty: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.bottom, 2)
            if items.isEmpty, let empty {
                Text(empty).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            ForEach(items) { item in
                HStack(spacing: 10) {
                    KeyCap(item.keys)
                    Text(item.label).font(.system(size: 12.5))
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
    }

    @ViewBuilder
    private var customizeButton: some View {
        if #available(macOS 14.0, *) {
            SettingsLink { Text("Customize…") }
                .simultaneousGesture(TapGesture().onEnded {
                    UserDefaults.standard.set("keyboard", forKey: "settingsTab")
                    dismiss()
                })
        } else {
            Button("Customize…") {
                UserDefaults.standard.set("keyboard", forKey: "settingsTab")
                dismiss()
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
    }
}

/// Keys drawn as a key cap: "⌃⌥N".
struct KeyCap: View {
    let keys: String
    init(_ keys: String) { self.keys = keys }

    var body: some View {
        Text(keys)
            .font(.system(size: 11.5, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .padding(.horizontal, 7)
            .frame(minWidth: 64, minHeight: 22)
            .background(
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color(nsColor: .controlBackgroundColor))
                    .shadow(color: .black.opacity(0.15), radius: 0, y: 1)
            )
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.primary.opacity(0.12)))
    }
}
