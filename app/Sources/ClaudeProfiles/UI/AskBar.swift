import AppKit
import Combine
import SwiftUI

// Ask Anywhere: a prompt bar over any app. Type, pick the account, and it
// opens as a new chat, a Claude Code session in a folder, or a Cowork task
// in that account, with your text already in the box (Claude doesn't send
// it until you do). Opens from a global shortcut, the menu bar, the Services
// menu (selected text, or a folder in Finder) and the Inbox.

enum AskMode: String, CaseIterable, Identifiable {
    case chat, code, cowork
    var id: String { rawValue }
    var title: String {
        switch self {
        case .chat: return "Chat"
        case .code: return "Code"
        case .cowork: return "Cowork"
        }
    }
    var symbol: String {
        switch self {
        case .chat: return "bubble.left.and.text.bubble.right"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .cowork: return "folder.badge.gearshape"
        }
    }
    var usesFolder: Bool { self != .chat }
}

/// The claude:// link for an ask. Claude reads `q` as the draft and
/// `folder` as where a Code session or Cowork task works.
enum AskLink {
    /// Claude keeps the first 14,336 characters of a linked prompt.
    static let maxPrompt = 14_000

    static func url(mode: AskMode, prompt: String, folder: String?) -> URL {
        let text = String(prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(maxPrompt))
        var query: [(String, String)] = []
        if !text.isEmpty { query.append(("q", text)) }
        if mode.usesFolder, let folder, !folder.isEmpty { query.append(("folder", folder)) }
        let base: String
        switch mode {
        case .chat:
            // A chat link with only `q` is one Claude opens without asking.
            if query.isEmpty { return ProfileStore.ClaudeAction.newChat.url }
            base = "claude://claude.ai/new"
        case .code: base = "claude://code/new"
        case .cowork: base = "claude://cowork/new"
        }
        guard !query.isEmpty else { return URL(string: base)! }
        return URL(string: base + "?" + query.map { "\($0.0)=\(encode($0.1))" }.joined(separator: "&"))!
    }

    /// Strict encoding: "+" and "&" must not survive, or URLSearchParams
    /// reads them as a space and a new parameter.
    static func encode(_ s: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }
}

@MainActor
final class AskModel: ObservableObject {
    @Published var prompt = ""
    @Published var mode = AskMode.chat
    @Published var profileID: String?
    @Published var folder: String?
    @Published private(set) var folders: [String] = []
    /// Where the text came from ("Selected text", "Finder"), shown as a hint.
    @Published var source: String?
    /// Why the chosen account isn't the obvious one, e.g. a limit.
    @Published private(set) var note: String?

    private var history: [String] { UserDefaults.standard.stringArray(forKey: "askHistory") ?? [] }
    private var historyIndex: Int?

    func reset(prompt: String = "", mode: AskMode? = nil, folder: String? = nil, source: String? = nil) {
        let store = ProfileStore.shared
        self.prompt = prompt
        self.source = source
        self.mode = mode ?? (UserDefaults.standard.string(forKey: "askMode").flatMap(AskMode.init) ?? .chat)
        historyIndex = nil
        folders = Self.recentFolders(store)
        if let folder {
            folders.removeAll { $0 == folder }
            folders.insert(folder, at: 0)
        }
        self.folder = folder ?? folders.first
        // The account you're in, unless it's out of room and another has some.
        note = nil
        var pick = store.currentProfile
        if let p = pick, let block = store.limits(of: p)?.blocking, let other = store.roomiest(excluding: p.id) {
            note = "\(p.displayName) is at its \(block.isSession ? "5-hour" : "weekly") limit"
                + (block.resetsAt.map { " until " + $0.formatted(date: .omitted, time: .shortened) } ?? "")
                + ". Using \(other.displayName)."
            pick = other
        }
        profileID = pick?.id
    }

    var profile: Profile? { ProfileStore.shared.profiles.first { $0.id == profileID } }

    func cycleProfile(_ delta: Int) {
        let all = ProfileStore.shared.profiles
        guard !all.isEmpty else { return }
        let i = all.firstIndex { $0.id == profileID } ?? 0
        profileID = all[(i + delta + all.count) % all.count].id
        note = nil
    }

    func pickProfile(_ n: Int) {
        let all = ProfileStore.shared.profiles
        guard all.indices.contains(n) else { return }
        profileID = all[n].id
        note = nil
    }

    func cycleFolder(_ delta: Int) {
        guard !folders.isEmpty else { return }
        let i = folders.firstIndex { $0 == folder } ?? -1
        folder = folders[(i + delta + folders.count) % folders.count]
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use Folder"
        panel.message = "Where should Claude work?"
        if let folder { panel.directoryURL = URL(fileURLWithPath: folder) }
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        folders.removeAll { $0 == url.path }
        folders.insert(url.path, at: 0)
        folder = url.path
    }

    /// ↑ in an empty box brings back earlier asks.
    func recall(_ delta: Int) -> Bool {
        let h = history
        guard !h.isEmpty, prompt.isEmpty || historyIndex != nil else { return false }
        let next = (historyIndex ?? -1) + delta
        guard next >= -1, next < h.count else { return true }
        historyIndex = next < 0 ? nil : next
        prompt = next < 0 ? "" : h[next]
        return true
    }

    func remember() {
        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        UserDefaults.standard.set(mode.rawValue, forKey: "askMode")
        guard !text.isEmpty else { return }
        var h = history.filter { $0 != text }
        h.insert(text, at: 0)
        UserDefaults.standard.set(Array(h.prefix(30)), forKey: "askHistory")
    }

    /// Project folders from recent Claude Code sessions, newest first.
    static func recentFolders(_ store: ProfileStore) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        let fromAgents = store.agents.compactMap { s in s.folder.map { ($0, s.lastActivity.timeIntervalSince1970) } }
        let fromHistory = store.insights.sessions.compactMap { s in s.cwd.map { ($0, s.end) } }
        for (path, _) in (fromAgents + fromHistory).sorted(by: { $0.1 > $1.1 }) {
            guard !seen.contains(path), path != Paths.home.path, FileManager.default.fileExists(atPath: path) else { continue }
            seen.insert(path)
            out.append(path)
            if out.count == 8 { break }
        }
        return out
    }
}

@MainActor
final class AskBar {
    static let shared = AskBar()
    private var panel: SwitcherPanel?
    private var monitor: Any?
    private let model = AskModel()

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() { isVisible ? close() : show() }

    func show(prompt: String = "", mode: AskMode? = nil, folder: String? = nil, source: String? = nil) {
        if panel == nil { build() }
        guard let panel else { return }
        QuickSwitcher.shared.close()
        model.reset(prompt: prompt, mode: mode, folder: folder, source: source)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let size = panel.frame.size
            panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2,
                                         y: visible.minY + visible.height * 0.64 - size.height / 2))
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
        let panel = SwitcherPanel(contentRect: NSRect(x: 0, y: 0, width: 680, height: 286),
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
        panel.onResign = { [weak self] in
            // The folder chooser takes focus for a moment; don't vanish under it.
            guard NSApp.modalWindow == nil else { return }
            self?.close()
        }
        let root = AskBarView(model: model, send: { [weak self] mode in self?.send(mode) },
                              close: { [weak self] in self?.close() })
            .environmentObject(ProfileStore.shared)
        panel.contentView = NSHostingView(rootView: root)
        self.panel = panel
    }

    func send(_ mode: AskMode? = nil) {
        if let mode { model.mode = mode }
        guard let p = model.profile else { return }
        model.remember()
        let url = AskLink.url(mode: model.mode, prompt: model.prompt, folder: model.folder)
        close()
        ProfileStore.shared.open(url, in: p)
    }

    /// Turns what's typed into a scheduled prompt (⌘S).
    func schedule() {
        let store = ProfileStore.shared
        let draft = store.newScheduleDraft(prompt: model.prompt, profileID: model.profileID,
                                           folder: model.mode.usesFolder ? model.folder : nil)
        close()
        store.showWindow(.schedules)
        store.scheduleDraft = draft
    }

    /// Return sends, ⇧↩ adds a line, ⌘↩ sends as a Code session, ⌥↩ as
    /// Cowork, Tab changes account, ⌘1–3 the mode, esc closes.
    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            switch event.keyCode {
            case 36, 76:
                if mods.contains(.shift) { return event }
                self.send(mods.contains(.command) ? .code : mods.contains(.option) ? .cowork : nil)
                return nil
            case 48:
                self.model.cycleProfile(mods.contains(.shift) ? -1 : 1)
                return nil
            case 53:
                self.close()
                return nil
            case 126 where mods.isDisjoint(with: [.option, .command]):
                return self.model.recall(1) ? nil : event
            case 125 where mods.isDisjoint(with: [.option, .command]):
                return self.model.recall(-1) ? nil : event
            case 126, 125:
                if mods.contains(.option), self.model.mode.usesFolder {
                    self.model.cycleFolder(event.keyCode == 125 ? 1 : -1)
                    return nil
                }
                return event
            default:
                if mods.contains(.command), event.charactersIgnoringModifiers == "s" {
                    self.schedule()
                    return nil
                }
                if mods.contains(.command), let n = Int(event.charactersIgnoringModifiers ?? "") {
                    if (1...3).contains(n) { self.model.mode = AskMode.allCases[n - 1]; return nil }
                }
                if mods.contains(.control), let n = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(n) {
                    self.model.pickProfile(n - 1)
                    return nil
                }
                return event
            }
        }
    }
}

struct AskBarView: View {
    @ObservedObject var model: AskModel
    @EnvironmentObject private var store: ProfileStore
    let send: (AskMode?) -> Void
    let close: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(model.profile?.color.swatch ?? .accentColor)
                    .padding(.top, 3)
                TextField(placeholder, text: $model.prompt, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 19))
                    .lineLimit(1...5)
                    .focused($focused)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 14)
            .frame(maxHeight: .infinity, alignment: .top)

            if let note = model.note ?? model.source.map({ "From \($0)" }) {
                Label(note, systemImage: model.note != nil ? "gauge.with.needle" : "text.quote")
                    .font(.system(size: 11.5))
                    .foregroundStyle(model.note != nil ? .orange : .secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 20)
                    .padding(.bottom, 8)
            }
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Picker("Mode", selection: $model.mode) {
                        ForEach(AskMode.allCases) { m in
                            Label(m.title, systemImage: m.symbol).tag(m)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 230)
                    Spacer()
                    Text("to").font(.system(size: 11.5)).foregroundStyle(.secondary)
                    accounts
                }
                if model.mode.usesFolder { folderRow }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            Divider()
            HStack(spacing: 14) {
                hint("↩", model.mode == .chat ? "new chat" : model.mode == .code ? "new Code session" : "new Cowork task")
                hint("⇧↩", "new line")
                hint("⇥", "account")
                hint("⌘S", "schedule")
                hint("⌘1–3", "mode")
                if model.mode.usesFolder { hint("⌥↑↓", "folder") }
                hint("esc", "close")
                Spacer()
                Text("Opens as a draft. You send it")
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            .font(.system(size: 10.5))
            .padding(.horizontal, 16)
            .frame(height: 30)
        }
        .frame(width: 680, height: 286)
        .background(VisualEffect(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
        .onAppear { focused = true }
        .onChange(of: model.profileID) { _ in focused = true }
    }

    private var placeholder: String {
        switch model.mode {
        case .chat: return "Ask Claude anything…"
        case .code: return "What should Claude Code do?"
        case .cowork: return "Describe the task…"
        }
    }

    private var accounts: some View {
        HStack(spacing: 6) {
            ForEach(Array(store.profiles.enumerated()), id: \.element.id) { i, p in
                let chosen = p.id == model.profileID
                let limits = store.limitsEnabled ? store.limits(of: p) : nil
                Button {
                    model.profileID = p.id
                } label: {
                    HStack(spacing: 5) {
                        Circle().fill(p.color.swatch).frame(width: 8, height: 8)
                        Text(p.displayName).font(.system(size: 12, weight: chosen ? .semibold : .regular))
                        if let s = limits?.session {
                            Text(LimitStyle.percent(s))
                                .font(.system(size: 10.5)).monospacedDigit()
                                .foregroundStyle(limits?.blocking != nil ? Color(nsColor: .systemRed) : .secondary)
                        }
                    }
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .background(Capsule().fill(chosen ? p.color.swatch.opacity(0.22) : Color.primary.opacity(0.06)))
                    .overlay(Capsule().strokeBorder(chosen ? p.color.swatch.opacity(0.7) : .clear))
                    .lineLimit(1)
                }
                .buttonStyle(.plain)
                .help("\(p.displayName)\(i < 9 ? "  ⌃\(i + 1)" : "")" + (store.isSignedOut(p) ? " · not signed in" : ""))
                .opacity(store.isSignedOut(p) ? 0.5 : 1)
            }
        }
    }

    private var folderRow: some View {
        HStack(spacing: 6) {
            Image(systemName: "folder").foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.folders, id: \.self) { path in
                        let chosen = path == model.folder
                        Button {
                            model.folder = path
                        } label: {
                            Text((path as NSString).lastPathComponent)
                                .font(.system(size: 11.5, weight: chosen ? .semibold : .regular))
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(chosen ? Color.accentColor.opacity(0.2) : Color.primary.opacity(0.06)))
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(chosen ? Color.accentColor.opacity(0.6) : .clear))
                        }
                        .buttonStyle(.plain)
                        .help(path)
                    }
                    if model.folders.isEmpty {
                        Text("No recent project folders").font(.system(size: 11.5)).foregroundStyle(.tertiary)
                    }
                }
            }
            Button("Choose…") { model.chooseFolder() }
                .controlSize(.small)
        }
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
        .fixedSize()
    }
}

/// The Services menu entries (right-click › Services in any app):
/// "Ask Claude…" for selected text and "New Claude Code Session Here" for
/// folders and files in Finder.
final class ServiceProvider: NSObject {
    @objc func askClaude(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let text = pboard.string(forType: .string) ?? ""
        DispatchQueue.main.async {
            AskBar.shared.show(prompt: text.isEmpty ? "" : text + "\n\n", mode: .chat, source: "selected text")
        }
    }

    @objc func codeHere(_ pboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString?>) {
        let urls = pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
        guard let first = urls.first else { return }
        var isDir: ObjCBool = false
        FileManager.default.fileExists(atPath: first.path, isDirectory: &isDir)
        let folder = isDir.boolValue ? first.path : first.deletingLastPathComponent().path
        DispatchQueue.main.async {
            AskBar.shared.show(mode: .code, folder: folder, source: "Finder · \((folder as NSString).lastPathComponent)")
        }
    }
}
