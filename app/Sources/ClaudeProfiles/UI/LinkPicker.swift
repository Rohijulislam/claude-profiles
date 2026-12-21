import AppKit
import SwiftUI

/// The popup that asks which profile a claude:// link is for. It appears when
/// the browser hands back a sign-in link (the link in Claude's email, Google,
/// SSO) and floats over the browser without bringing this app's window up.
///
/// The profile that is most likely waiting for the link (running and signed
/// out) is preselected and listed first, so Return is usually all it takes.
@MainActor
final class LinkPicker {
    static let shared = LinkPicker()
    private var panel: SwitcherPanel?
    private var monitor: Any?
    private let model = LinkPickerModel()
    private var completion: ((Profile) -> Void)?

    var isVisible: Bool { panel?.isVisible == true }
    /// For tests and the CLI: what the open picker is showing.
    var current: LinkPickerModel { model }

    func present(_ url: URL, completion: @escaping (Profile) -> Void) {
        // Browsers sometimes open the same link twice; one popup is enough.
        if isVisible, model.url == url {
            panel?.makeKeyAndOrderFront(nil)
            return
        }
        self.completion = completion
        let store = ProfileStore.shared
        model.load(url: url, profiles: store.profiles, running: Set(store.running.keys), signIn: store.signIn,
                   lastLaunched: UserDefaults.standard.string(forKey: ProfileService.lastLaunchedKey))
        if panel == nil { build() }
        guard let panel else { return }
        panel.contentView?.layoutSubtreeIfNeeded()
        let size = panel.contentView?.fittingSize ?? panel.frame.size
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            panel.setFrame(NSRect(x: visible.midX - size.width / 2,
                                  y: visible.minY + visible.height * 0.58 - size.height / 2,
                                  width: size.width, height: size.height), display: true)
        }
        panel.alphaValue = 0
        panel.makeKeyAndOrderFront(nil)
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = 0.14
            panel.animator().alphaValue = 1
        }
        installMonitor()
    }

    func choose(_ profile: Profile) {
        let done = completion
        close()
        done?(profile)
    }

    func cancel() { close() }

    private func close() {
        completion = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        panel?.orderOut(nil)
    }

    private func build() {
        let panel = SwitcherPanel(contentRect: NSRect(x: 0, y: 0, width: 540, height: 420),
                                  styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
                                  backing: .buffered, defer: false)
        panel.isFloatingPanel = true
        panel.level = .modalPanel
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isMovableByWindowBackground = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        // Stays up when you click away (say, back to the email): the link is
        // only used once, so it waits for an answer.
        panel.onResign = nil
        let root = LinkPickerView(model: model,
                                  choose: { [weak self] p in self?.choose(p) },
                                  cancel: { [weak self] in self?.cancel() })
            .environmentObject(ProfileStore.shared)
        let host = NSHostingView(rootView: root)
        host.sizingOptions = [.intrinsicContentSize]
        panel.contentView = host
        self.panel = panel
    }

    private func installMonitor() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            guard let self, event.window === self.panel else { return event }
            switch event.keyCode {
            case 125: self.model.move(1); return nil          // down
            case 126: self.model.move(-1); return nil         // up
            case 36, 76:                                     // return, enter
                if let p = self.model.selected { self.choose(p) }
                return nil
            case 53: self.cancel(); return nil               // escape
            default:
                if let n = Int(event.charactersIgnoringModifiers ?? ""), (1...9).contains(n),
                   n <= self.model.rows.count {
                    self.choose(self.model.rows[n - 1])
                    return nil
                }
                return event
            }
        }
    }
}

@MainActor
final class LinkPickerModel: ObservableObject {
    @Published private(set) var url = URL(string: "claude://claude.ai")!
    @Published private(set) var kind = LinkKind.other
    @Published private(set) var rows: [Profile] = []
    @Published private(set) var suggestedID: String?
    @Published var index = 0
    private(set) var running: Set<String> = []
    private(set) var signIn: [String: SignIn.State] = [:]

    var selected: Profile? { rows.indices.contains(index) ? rows[index] : nil }

    func load(url: URL, profiles: [Profile], running: Set<String>, signIn: [String: SignIn.State],
              lastLaunched: String?) {
        self.url = url
        self.running = running
        self.signIn = signIn
        kind = LinkKind(url)
        let signedOut = Set(signIn.filter { $0.value == .signedOut }.keys)
        suggestedID = LinkRouter.suggest(for: kind, profiles: profiles, running: running,
                                         signedOut: signedOut, lastLaunched: lastLaunched)
        // Suggested first, then running ones, then most recently used.
        rows = profiles.sorted { a, b in
            let ka = (a.id == suggestedID ? 0 : 1, running.contains(a.id) ? 0 : 1)
            let kb = (b.id == suggestedID ? 0 : 1, running.contains(b.id) ? 0 : 1)
            if ka != kb { return ka < kb }
            return (a.lastUsed ?? .distantPast) > (b.lastUsed ?? .distantPast)
        }
        index = 0
    }

    func move(_ delta: Int) {
        guard !rows.isEmpty else { return }
        index = (index + delta + rows.count) % rows.count
    }

    func isRunning(_ p: Profile) -> Bool { running.contains(p.id) }
    func state(_ p: Profile) -> SignIn.State { signIn[p.id] ?? .unknown }

    /// "Waiting for sign-in" when the suggestion is a running, signed-out
    /// profile and the link signs in; otherwise just "Suggested".
    func suggestionLabel(_ p: Profile) -> String? {
        guard p.id == suggestedID else { return nil }
        if kind.isSignIn, isRunning(p), state(p) == .signedOut { return "Waiting for sign-in" }
        return "Suggested"
    }
}

struct LinkPickerView: View {
    @ObservedObject var model: LinkPickerModel
    @EnvironmentObject private var store: ProfileStore
    let choose: (Profile) -> Void
    let cancel: () -> Void

    private let width: CGFloat = 540
    private let rowHeight: CGFloat = 60

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.6)
            list
            Divider().opacity(0.6)
            footer
        }
        .frame(width: width)
        .background(VisualEffect(material: .popover))
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(Color.white.opacity(0.12)))
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(LinearGradient(colors: [Color(red: 0.85, green: 0.47, blue: 0.34),
                                                  Color(red: 0.72, green: 0.33, blue: 0.24)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: model.kind.symbol)
                    .font(.system(size: 21, weight: .semibold))
                    .foregroundStyle(.white)
                    .symbolRenderingMode(.hierarchical)
            }
            .frame(width: 50, height: 50)
            .shadow(color: .black.opacity(0.18), radius: 4, y: 2)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    Text(model.kind.title)
                        .font(.system(size: 17, weight: .semibold))
                    Text(model.kind.label.uppercased())
                        .font(.system(size: 9.5, weight: .bold))
                        .tracking(0.4)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .foregroundStyle(.secondary)
                        .background(Capsule().fill(Color.secondary.opacity(0.14)))
                }
                Text(model.kind.subtitle)
                    .font(.system(size: 12.5))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 5) {
                    Image(systemName: "link").font(.system(size: 9, weight: .semibold))
                    Text(model.url.safeDisplay)
                        .font(.system(size: 11, design: .monospaced))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                .foregroundStyle(.tertiary)
                .padding(.top, 1)
            }
            Spacer(minLength: 0)
            Button(action: cancel) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(Color.secondary.opacity(0.14)))
            }
            .buttonStyle(.plain)
            .help("Cancel (esc)")
            .accessibilityLabel("Cancel")
        }
        .padding(.horizontal, 20)
        .padding(.top, 20)
        .padding(.bottom, 16)
    }

    private var list: some View {
        let visible = min(CGFloat(model.rows.count), 5.5)
        return ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 4) {
                    ForEach(Array(model.rows.enumerated()), id: \.element.id) { i, p in
                        PickerRow(profile: p,
                                  type: store.type(of: p),
                                  number: i < 9 ? i + 1 : nil,
                                  selected: i == model.index,
                                  running: model.isRunning(p),
                                  state: model.state(p),
                                  account: store.account(of: p),
                                  badge: model.suggestionLabel(p),
                                  choose: { choose(p) })
                            .id(p.id)
                    }
                }
                .padding(10)
            }
            .frame(height: visible * (rowHeight + 4) + 16)
            .onChange(of: model.index) { i in
                if model.rows.indices.contains(i) {
                    withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(model.rows[i].id) }
                }
            }
        }
    }

    private var footer: some View {
        HStack(spacing: 14) {
            hint("↑↓", "choose")
            hint("1–9", "pick")
            hint("esc", "cancel")
            Spacer()
            Button("Cancel", action: cancel)
                .controlSize(.large)
            Button {
                if let p = model.selected { choose(p) }
            } label: {
                Text(model.selected.map { "Open in \($0.displayName)" } ?? "Open")
                    .lineLimit(1)
                    .fixedSize()
                    .frame(minWidth: 90)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .disabled(model.selected == nil)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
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

private struct PickerRow: View {
    let profile: Profile
    let type: ProfileType?
    let number: Int?
    let selected: Bool
    let running: Bool
    let state: SignIn.State
    let account: AccountInfo?
    let badge: String?
    let choose: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: choose) {
            HStack(spacing: 12) {
                ProfileIcon(color: profile.color, running: running, size: 38)
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 7) {
                        Text(profile.displayName)
                            .font(.system(size: 14, weight: .semibold))
                            .lineLimit(1)
                        if let type { TypeBadge(type: type) }
                    }
                    status
                }
                Spacer(minLength: 8)
                if let badge {
                    HStack(spacing: 4) {
                        Image(systemName: badge == "Suggested" ? "sparkles" : "hourglass")
                            .font(.system(size: 9, weight: .bold))
                        Text(badge).font(.system(size: 11, weight: .semibold))
                    }
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .foregroundStyle(Color.accentColor)
                    .background(Capsule().fill(Color.accentColor.opacity(0.14)))
                }
                if let number {
                    Text("\(number)")
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.12)))
                }
            }
            .padding(.horizontal, 12)
            .frame(height: 60)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? Color.accentColor.opacity(0.16)
                          : hovering ? Color.primary.opacity(0.06) : Color.clear)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.7) : Color.clear, lineWidth: 1.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("Open in \(profile.displayName)")
    }

    private var status: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Circle().fill(running ? Color.green : Color.secondary.opacity(0.45)).frame(width: 6, height: 6)
                Text(running ? "Running" : "Not running")
            }
            switch state {
            case .signedIn:
                Label(account?.email ?? "Signed in", systemImage: "checkmark.circle.fill")
                    .labelStyle(TightLabel())
                    .truncationMode(.middle)
            case .signedOut:
                Label("Not signed in", systemImage: "exclamationmark.circle.fill")
                    .labelStyle(TightLabel())
                    .foregroundStyle(Color.orange)
            case .unknown:
                Text(profile.lastUsed == nil ? "Never opened" : RelativeTime.lastUsed(profile.lastUsed))
            }
        }
        .font(.system(size: 11.5))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

/// Icon and title with a small gap, for dense status lines.
struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 10))
            configuration.title
        }
    }
}
