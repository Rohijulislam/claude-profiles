import AppKit
import SwiftUI

// The Agent Inbox in the main window and the menu bar: every Claude Code
// session from every account, grouped by what it needs from you.

enum InboxFilter: String, CaseIterable, Identifiable {
    case all, attention, working, done
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .attention: return "Needs You"
        case .working: return "Working"
        case .done: return "Done"
        }
    }

    func includes(_ s: AgentSession.State) -> Bool {
        switch self {
        case .all: return true
        case .attention: return s == .needsYou || s == .review
        case .working: return s == .working
        case .done: return s == .done
        }
    }
}

extension AgentSession.State {
    var tint: Color {
        switch self {
        case .needsYou: return Color(nsColor: .systemOrange)
        case .review: return Color(nsColor: .systemPurple)
        case .working: return Color(nsColor: .systemBlue)
        case .done: return Color(nsColor: .systemGreen)
        }
    }
}

struct InboxView: View {
    @EnvironmentObject private var store: ProfileStore
    @AppStorage("inboxFilter") private var filter = InboxFilter.all

    private var sessions: [AgentSession] { store.inbox.filter { filter.includes($0.state) } }

    var body: some View {
        let items = sessions
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if !store.agentAlertsOn {
                    Callout(icon: "bell.badge.fill", tint: .orange,
                            title: "Get a ping when a session needs you",
                            message: "A notification when any account's Claude Code session asks a question, is ready for review or finishes. Click it to jump straight in.") {
                        Button("Turn On Alerts") { store.setAgentAlerts(true) }
                            .buttonStyle(.borderedProminent)
                    }
                }
                if items.isEmpty {
                    EmptyState(symbol: filter == .attention ? "checkmark.circle" : "tray",
                               title: filter == .attention ? "Nothing needs you" : "All quiet",
                               message: "Claude Code sessions from every profile show up here as they run: what's working, what's waiting on you and what's done.") {
                        EmptyView()
                    }
                } else {
                    ForEach(AgentSession.State.allCases, id: \.self) { state in
                        let group = items.filter { $0.state == state }
                        if !group.isEmpty { section(state, group) }
                    }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Picker("Show", selection: $filter) {
                    ForEach(InboxFilter.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Filter sessions")
            }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Inbox").font(.system(size: 24, weight: .bold))
            Text(summary).font(.system(size: 13)).foregroundStyle(.secondary)
            Spacer()
            Button {
                store.showWindow()
                AskBar.shared.show()
            } label: {
                Label("Ask Claude", systemImage: "sparkles")
            }
            .controlSize(.small)
            .help("Start a chat or Code session in any account")
        }
    }

    private var summary: String {
        let all = store.inbox
        var parts: [String] = []
        let waiting = all.filter { $0.state == .needsYou }.count
        let review = all.filter { $0.state == .review }.count
        let working = all.filter { $0.state == .working }.count
        let done = all.filter { $0.state == .done }.count
        if waiting > 0 { parts.append("\(waiting) need\(waiting == 1 ? "s" : "") you") }
        if review > 0 { parts.append("\(review) to review") }
        if working > 0 { parts.append("\(working) working") }
        if done > 0 { parts.append("\(done) done today") }
        return parts.isEmpty ? "Every account, every Claude Code session" : parts.joined(separator: " · ")
    }

    private func section(_ state: AgentSession.State, _ group: [AgentSession]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: state.symbol).foregroundStyle(state.tint)
                Text(state == .done ? "DONE TODAY" : state.title.uppercased())
                Text("\(group.count)").foregroundStyle(.tertiary)
                Spacer()
                if state != .working && group.count > 1 {
                    Button("Clear All") { withAnimation { store.dismiss(group) } }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11))
                }
            }
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.secondary)
            VStack(spacing: 8) {
                ForEach(group) { s in
                    AgentCard(session: s, profile: store.profiles.first { $0.id == s.profileID })
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .animation(.easeOut(duration: 0.2), value: group.map(\.id))
    }
}

/// One session in the Inbox.
struct AgentCard: View {
    @EnvironmentObject private var store: ProfileStore
    let session: AgentSession
    let profile: Profile?
    @State private var hovering = false

    private var s: AgentSession { session }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack(alignment: .bottomTrailing) {
                if let profile {
                    ProfileIcon(color: profile.color, size: 34)
                }
                Image(systemName: s.state.symbol)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 18, height: 18)
                    .background(Circle().fill(s.state.tint))
                    .overlay(Circle().strokeBorder(Color(nsColor: .controlBackgroundColor), lineWidth: 2))
                    .offset(x: 5, y: 5)
            }
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    if !s.seen && s.state != .working {
                        Circle().fill(Color.accentColor).frame(width: 7, height: 7)
                            .help("Not opened since it finished")
                    }
                    Text(s.title).font(.system(size: 13.5, weight: .semibold)).lineLimit(1)
                    Spacer(minLength: 8)
                    when
                }
                Text(meta).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                if let detail = s.detail {
                    detailView(detail)
                }
            }
            VStack {
                Spacer(minLength: 0)
                actions
            }
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(s.state == .needsYou ? s.state.tint.opacity(0.45) : Color(nsColor: .separatorColor).opacity(hovering ? 1 : 0.6))
        )
        .shadow(color: .black.opacity(hovering ? 0.08 : 0.03), radius: hovering ? 8 : 3, y: 2)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { store.openAgent(s) }
        .contextMenu {
            Button("Open in \(profile?.displayName ?? "Claude")") { store.openAgent(s) }
            if let folder = s.folder {
                Button("Show Folder in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)]) }
                Button("Copy Folder Path") { copy(folder) }
            }
            if let detail = s.detail { Button("Copy Summary") { copy(detail) } }
            if s.state != .working {
                Divider()
                Button("Dismiss") { withAnimation { store.dismiss([s]) } }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(s.title), \(s.state.title), \(profile?.displayName ?? "")")
        .accessibilityAction(named: "Open") { store.openAgent(s) }
    }

    private var meta: String {
        [profile?.displayName, s.folderName, s.modelName, s.turns > 0 ? "\(s.turns) turn\(s.turns == 1 ? "" : "s")" : nil]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder
    private var when: some View {
        if s.state == .working {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text(Self.elapsed(ctx.date.timeIntervalSince(s.turnStarted ?? s.lastActivity)))
                        .monospacedDigit()
                }
                .font(.system(size: 11)).foregroundStyle(s.state.tint)
            }
        } else {
            Text(RelativeTime.short(s.turnEnded ?? s.lastActivity))
                .font(.system(size: 11)).foregroundStyle(.tertiary)
        }
    }

    static func elapsed(_ t: TimeInterval) -> String {
        let t = max(0, Int(t))
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }

    @ViewBuilder
    private func detailView(_ detail: String) -> some View {
        if s.state == .needsYou {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1.5).fill(s.state.tint).frame(width: 3)
                Text(detail)
                    .font(.system(size: 12.5))
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(4)
                    .textSelection(.enabled)
            }
            .padding(.vertical, 6).padding(.horizontal, 8)
            .background(RoundedRectangle(cornerRadius: 8).fill(s.state.tint.opacity(0.08)))
            .padding(.top, 2)
        } else {
            Text(detail)
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var actions: some View {
        HStack(spacing: 6) {
            if s.state != .working {
                Button {
                    withAnimation { store.dismiss([s]) }
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .help("Dismiss until its next turn")
                .opacity(hovering ? 1 : 0)
            }
            Button(s.state == .needsYou ? "Reply" : s.state == .review ? "Review" : "Open") { store.openAgent(s) }
                .buttonStyle(.borderedProminent)
                .tint(s.state == .needsYou ? s.state.tint : (profile?.color.swatch ?? .accentColor))
                .controlSize(.small)
                .help("Open this session in \(profile?.displayName ?? "its profile")")
        }
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }
}

/// The Inbox's top items for the menu bar panel.
struct InboxMenuSection: View {
    @EnvironmentObject private var store: ProfileStore
    let showMain: () -> Void

    var body: some View {
        let attention = store.inbox.filter { $0.state == .needsYou || $0.state == .review }
        let working = store.inbox.filter { $0.state == .working }
        if !attention.isEmpty || !working.isEmpty {
            VStack(alignment: .leading, spacing: 2) {
                HStack {
                    Text(attention.isEmpty ? "AGENTS" : "NEEDS YOU")
                        .font(.system(size: 10.5, weight: .semibold)).foregroundStyle(.secondary)
                    if !attention.isEmpty { Text("\(attention.count)").font(.system(size: 10.5)).foregroundStyle(.tertiary) }
                    Spacer()
                    if !working.isEmpty {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini)
                            Text("\(working.count) working")
                        }
                        .font(.system(size: 10.5)).foregroundStyle(.secondary)
                    }
                    Button("Inbox") { showMain() }
                        .buttonStyle(.borderless).font(.system(size: 10.5))
                }
                .padding(.horizontal, 14).padding(.top, 6).padding(.bottom, 2)
                ForEach(attention.prefix(3)) { s in
                    InboxMenuRow(session: s, profile: store.profiles.first { $0.id == s.profileID })
                }
            }
            .padding(.bottom, 6)
        }
    }
}

private struct InboxMenuRow: View {
    @EnvironmentObject private var store: ProfileStore
    let session: AgentSession
    let profile: Profile?
    @State private var hovering = false

    var body: some View {
        Button {
            MenuBarPanel.close()
            store.openAgent(session)
        } label: {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: session.state.symbol)
                    .foregroundStyle(session.state.tint)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                    Text(session.detail ?? session.state.title)
                        .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2)
                    Text([profile?.displayName, session.folderName].compactMap { $0 }.joined(separator: " · "))
                        .font(.system(size: 10.5)).foregroundStyle(.tertiary).lineLimit(1)
                }
                Spacer(minLength: 4)
            }
            .padding(.horizontal, 8).padding(.vertical, 5)
            .background(RoundedRectangle(cornerRadius: 8).fill(hovering ? Color.primary.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 6)
        .onHover { hovering = $0 }
        .help("Open in \(profile?.displayName ?? "Claude")")
    }
}
