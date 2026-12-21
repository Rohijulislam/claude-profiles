import AppKit
import Combine
import SwiftUI

/// Spotlight-style panel: type a few letters, press Return, you're in that
/// profile. Opens with ⌘K in the app or ⌥⌘K from anywhere. It floats over
/// every app without activating this one, so the main window stays put.
@MainActor
final class QuickSwitcher {
    static let shared = QuickSwitcher()
    private var panel: SwitcherPanel?
    private var monitor: Any?
    private let model = SwitcherModel()

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { isVisible ? close() : show() }

    func show() {
        if panel == nil { build() }
        guard let panel else { return }
        model.reset(profiles: ProfileStore.shared.profiles)
        ProfileStore.shared.poll()
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2,
                                         y: visible.minY + visible.height * 0.62 - size.height / 2))
        }
        panel.makeKeyAndOrderFront(nil)
        installMonitor()
    }

    func close() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.orderOut(nil)
    }

    private func build() {
        let panel = SwitcherPanel(contentRect: NSRect(x: 0, y: 0, width: 600, height: 400),
                                  styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                                  backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.onResign = { [weak self] in self?.close() }
        let root = QuickSwitcherView(model: model, open: { [weak self] p in self?.open(p) })
            .environmentObject(ProfileStore.shared)
        panel.contentView = NSHostingView(rootView: root)
        self.panel = panel
    }

    private func open(_ profile: Profile) {
        close()
        ProfileStore.shared.launch(profile)
    }

    private func run(_ action: ProfileStore.ClaudeAction, in profile: Profile) {
        close()
        ProfileStore.shared.perform(action, in: profile)
    }

    /// Arrow keys, Return, Escape and ⌘1–9 while the panel is key. The text
    /// field never sees these, so typing stays plain search.
    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window is SwitcherPanel else { return event }
            switch event.keyCode {
            case 125: self.model.move(1); return nil          // down
            case 126: self.model.move(-1); return nil         // up
            case 36, 76:                                     // return, enter
                guard let p = self.model.selected else { return nil }
                let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
                if mods.contains(.command) { self.run(.newChat, in: p) }
                else if mods.contains(.option) { self.run(.newCodeSession, in: p) }
                else { self.open(p) }
                return nil
            case 53: self.close(); return nil                // escape
            default:
                if event.modifierFlags.contains(.command),
                   let n = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(n),
                   n <= self.model.results.count {
                    self.open(self.model.results[n - 1])
                    return nil
                }
                return event
            }
        }
    }
}

final class SwitcherPanel: NSPanel {
    var onResign: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func resignKey() {
        super.resignKey()
        onResign?()
    }
}

@MainActor
final class SwitcherModel: ObservableObject {
    @Published var query = "" { didSet { filter() } }
    @Published private(set) var results: [Profile] = []
    @Published var index = 0
    private var all: [Profile] = []

    var selected: Profile? { results.indices.contains(index) ? results[index] : nil }

    func reset(profiles: [Profile]) {
        // Most recently used first: ⌥⌘K then Return goes back to the last one.
        all = profiles.sorted { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        query = ""
        filter()
    }

    func move(_ delta: Int) {
        guard !results.isEmpty else { return }
        index = (index + delta + results.count) % results.count
    }

    private func filter() {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty {
            results = all
        } else {
            let types = ProfileStore.shared.types
            results = all
                .compactMap { p -> (Profile, Int)? in
                    let type = TypeStore.find(p.typeID, in: types)?.name ?? ""
                    guard let score = Self.score(q, [p.displayName, p.note, type, p.slug]) else { return nil }
                    return (p, score)
                }
                .sorted { $0.1 > $1.1 }
                .map(\.0)
        }
        index = 0
    }

    /// Prefix beats word-start beats substring beats in-order letters.
    private static func score(_ q: String, _ fields: [String]) -> Int? {
        var best: Int?
        for (i, field) in fields.enumerated() {
            let f = field.lowercased()
            guard !f.isEmpty else { continue }
            let weight = i == 0 ? 4 : 1
            var s: Int?
            if f.hasPrefix(q) { s = 100 }
            else if f.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).contains(where: { $0.hasPrefix(q) }) { s = 70 }
            else if f.contains(q) { s = 50 }
            else if subsequence(q, f) { s = 20 }
            if let s { best = max(best ?? 0, s * weight) }
        }
        return best
    }

    private static func subsequence(_ q: String, _ s: String) -> Bool {
        var it = s.makeIterator()
        outer: for c in q {
            while let n = it.next() { if n == c { continue outer } }
            return false
        }
        return true
    }
}

struct QuickSwitcherView: View {
    @ObservedObject var model: SwitcherModel
    @EnvironmentObject private var store: ProfileStore
    let open: (Profile) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.secondary)
                TextField("Switch to a Claude profile…", text: $model.query)
                    .textFieldStyle(.plain)
                    .font(.system(size: 22, weight: .regular))
                    .focused($focused)
            }
            .padding(.horizontal, 20)
            .frame(height: 62)
            Divider()
            if model.results.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "questionmark.circle").font(.system(size: 26)).foregroundStyle(.tertiary)
                    Text("No profile matches “\(model.query)”").foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(Array(model.results.enumerated()), id: \.element.id) { i, p in
                                row(p, index: i)
                                    .id(p.id)
                                    .onTapGesture { open(p) }
                                    .onHover { if $0 { model.index = i } }
                            }
                        }
                        .padding(8)
                    }
                    .onChange(of: model.index) { i in
                        if model.results.indices.contains(i) { proxy.scrollTo(model.results[i].id) }
                    }
                }
            }
            Divider()
            HStack(spacing: 14) {
                hint("↑↓", "move")
                hint("↩", "open")
                hint("⌘↩", "new chat")
                hint("⌥↩", "new code session")
                hint("esc", "close")
                Spacer()
                Text(AppInfo.productName).foregroundStyle(.tertiary)
            }
            .font(.system(size: 11))
            .padding(.horizontal, 16)
            .frame(height: 32)
        }
        .frame(width: 600, height: 400)
        .background(VisualEffect(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        .onAppear { focused = true }
        .onChange(of: model.query) { _ in focused = true }
    }

    private func row(_ p: Profile, index: Int) -> some View {
        let selected = index == model.index
        let running = store.isRunning(p)
        return HStack(spacing: 12) {
            ProfileIcon(color: p.color, running: running, size: 34)
            VStack(alignment: .leading, spacing: 2) {
                Text(p.displayName).font(.system(size: 14, weight: .semibold))
                Text([store.type(of: p)?.name, store.account(of: p)?.email ?? (p.note.isEmpty ? nil : p.note)].compactMap { $0 }.joined(separator: " · ")
                     .ifEmpty(p.isDefault ? "Main Claude install" : RelativeTime.lastUsed(p.lastUsed)))
                    .font(.system(size: 12))
                    .foregroundStyle(selected ? Color.white.opacity(0.85) : .secondary)
                    .lineLimit(1)
            }
            Spacer()
            if store.limitsEnabled, let limits = store.limits(of: p) {
                Text(Self.limitText(limits))
                    .font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(selected ? Color.white.opacity(0.85)
                                     : limits.blocking != nil ? Color(nsColor: .systemRed) : .secondary)
                    .help(LimitStyle.help(limits, now: Date()))
            }
            if running {
                Text("Running")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 7).padding(.vertical, 2)
                    .background(Capsule().fill(selected ? Color.white.opacity(0.22) : Color.green.opacity(0.16)))
                    .foregroundStyle(selected ? Color.white : Color.green)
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
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(selected ? Color.accentColor : Color.clear)
        )
        .contentShape(Rectangle())
    }

    /// "5h 63% · 7d 68%", or when it's held back, when it's back.
    static func limitText(_ l: PlanLimits, now: Date = Date()) -> String {
        if let b = l.blocking {
            return "Limit reached" + (b.resetsAt.map { " · back " + ResetTime.back($0, now: now) } ?? "")
        }
        return [l.session, l.weekly].compactMap { $0 }.map { "\($0.shortTitle) \(LimitStyle.percent($0))" }
            .joined(separator: " · ")
    }

    private func hint(_ key: String, _ label: String) -> some View {
        HStack(spacing: 4) {
            Text(key)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .padding(.horizontal, 5).padding(.vertical, 1)
                .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)))
            Text(label)
        }
        .foregroundStyle(.secondary)
    }
}

private extension String {
    func ifEmpty(_ fallback: String) -> String { isEmpty ? fallback : self }
}
