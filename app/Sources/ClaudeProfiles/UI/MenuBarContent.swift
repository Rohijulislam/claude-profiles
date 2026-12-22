import AppKit
import SwiftUI

/// The menu bar panel: every profile with its live state, one click to launch
/// or bring it forward, and Claude's own actions (new chat, new Code session,
/// continue the last one) aimed at the right account.
struct MenuBarContent: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.openWindow) private var openWindow
    @State private var query = ""

    private var running: [Profile] { filtered.filter { store.isRunning($0) } }
    private var idle: [Profile] { filtered.filter { !store.isRunning($0) } }

    private var filtered: [Profile] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        // Your arrangement, so each row's ⌃⌥ shortcut reads in order.
        let all = store.profiles
        guard !q.isEmpty else { return all }
        return all.filter { p in
            [p.displayName, p.note, store.type(of: p)?.name ?? ""].contains { $0.lowercased().contains(q) }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            if store.profiles.count > 5 { search }
            notices
            if query.isEmpty { InboxMenuSection(showMain: { showMain(); store.sidebarRequest = .inbox }) }
            if query.isEmpty { recentSessions }
            Divider().opacity(0.5)
            list
            Divider().opacity(0.5)
            footer
        }
        .frame(width: store.limitsEnabled ? 396 : 360)
        .onAppear { store.refreshLimits(olderThan: 120) }
    }

    // MARK: Header

    private var header: some View {
        HStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(AppInfo.productName).font(.system(size: 13, weight: .semibold))
                Text(summary).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.85)
            }
            Spacer()
            HeaderButton(symbol: "sparkles", help: "Ask Claude (⌃⌥A)") {
                MenuBarPanel.close()
                AskBar.shared.show()
            }
            HeaderButton(symbol: "bookmark", help: "Saved Prompts" + (store.shortcuts.combo(for: .prompts).map { " (\($0.display))" } ?? "")) {
                MenuBarPanel.close()
                AskBar.shared.showPrompts()
            }
            HeaderButton(symbol: "plus", help: "New Profile") {
                showMain()
                store.presentNewProfile = true
            }
            HeaderButton(symbol: "macwindow", help: "Open \(AppInfo.productName)") { showMain() }
            settingsButton
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 10)
    }

    private var summary: String {
        let total = store.profiles.count
        let on = store.running.count
        var parts = [on == 0 ? "\(total) profile\(total == 1 ? "" : "s"), none running" : "\(on) running"]
        let memory = store.resources.values.reduce(Int64(0)) { $0 + $1.memory }
        if memory > 0 { parts.append(memory.byteString) }
        if store.todayTotal >= 60 { parts.append("\(store.todayTotal.durationString) today") }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private var settingsButton: some View {
        if #available(macOS 14.0, *) {
            SettingsLink {
                HeaderIcon(symbol: "gearshape")
            }
            .buttonStyle(.plain)
            .help("Settings")
            .accessibilityLabel("Settings")
            .simultaneousGesture(TapGesture().onEnded { MenuBarPanel.close() })
        } else {
            HeaderButton(symbol: "gearshape", help: "Settings") {
                MenuBarPanel.close()
                NSApp.activate(ignoringOtherApps: true)
                NSApp.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
    }

    private var search: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Filter profiles", text: $query).textFieldStyle(.plain)
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.tertiary) }
                    .buttonStyle(.plain)
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 9)
        .frame(height: 26)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(0.06)))
        .padding(.horizontal, 12)
        .padding(.bottom, 10)
    }

    // MARK: Notices

    /// Running profiles that can't send right now, with the window in the way.
    private var limitedRunning: [(Profile, LimitWindow)] {
        guard store.limitsEnabled else { return [] }
        return store.profiles.compactMap { p in
            guard store.isRunning(p), let w = store.limits(of: p)?.blocking else { return nil }
            return (p, w)
        }
    }

    @ViewBuilder
    private var notices: some View {
        let waiting = store.profiles.filter { store.isRunning($0) && store.isSignedOut($0) }
        if Paths.claudeApp == nil {
            Notice(symbol: "exclamationmark.triangle.fill", tint: .orange,
                   text: "Claude Desktop isn't installed.", action: "Download") {
                NSWorkspace.shared.open(URL(string: "https://claude.ai/download")!)
            }
        }
        ForEach(store.profiles.filter { store.inMainApp.contains($0.id) }) { p in
            Notice(symbol: "exclamationmark.triangle.fill", tint: .orange,
                   text: "\(p.displayName) runs inside the main Claude app, so the Dock's Claude opens it, not Default.",
                   action: "Fix") {
                store.moveToOwnApp(p)
            }
        }
        ForEach(waiting) { p in
            Notice(symbol: "person.crop.circle.badge.exclamationmark", tint: .orange,
                   text: "\(p.displayName) is waiting for you to sign in.", action: "Show") {
                store.launch(p)
            }
        }
        ForEach(limitedRunning, id: \.0.id) { p, window in
            let other = store.roomiest(excluding: p.id)
            Notice(symbol: "hourglass", tint: .red,
                   text: "\(p.displayName) reached its \(window.isSession ? "5-hour" : "weekly") limit"
                       + (window.resetsAt.map { ". Back " + ResetTime.back($0) } ?? "")
                       + (other.map { ". \($0.displayName) has room." } ?? "."),
                   action: other.map { "Open \($0.displayName)" },
                   perform: other.map { o in { store.launch(o) } })
        }
        let wrong = store.wrongIdentities
        if let first = wrong.first, let identity = first.identity {
            Notice(symbol: "person.text.rectangle", tint: .orange,
                   text: wrong.count == 1 ? "\(first.name) would commit as \(first.email ?? "no one"), not \(identity.email)."
                       : "\(wrong.count) projects would commit with the wrong Git email.",
                   action: "Review") {
                showMain()
                store.sidebarRequest = .identity
            }
        }
        if !store.outdated.isEmpty {
            Notice(symbol: "arrow.down.circle.fill", tint: .accentColor,
                   text: "Claude was updated. \(store.outdated.count == 1 ? "1 profile updates" : "\(store.outdated.count) profiles update") on next launch.",
                   action: nil, perform: nil)
        }
    }

    // MARK: Jump back in

    /// The last few Claude Code sessions (past 3 days), one click to continue.
    @ViewBuilder
    private var recentSessions: some View {
        let recent = store.insights.sessions(in: ActivityLog.dayKeys(count: 3, ending: Date()))
            .filter { s in s.continueURL != nil && store.profiles.contains { $0.id == s.profileID } }
            .prefix(3)
        if !recent.isEmpty {
            Divider().opacity(0.5)
            VStack(alignment: .leading, spacing: 1) {
                sectionTitle("Jump Back In", count: nil)
                ForEach(Array(recent)) { s in RecentSessionRow(session: s) }
            }
            .padding(.horizontal, 6)
            .padding(.bottom, 6)
        }
    }

    // MARK: List

    private var list: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                if filtered.isEmpty {
                    Text(store.profiles.isEmpty ? "No profiles yet" : "No profile matches “\(query)”")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                }
                if !running.isEmpty {
                    sectionTitle("Running", count: running.count)
                    ForEach(running) { row($0) }
                }
                if !idle.isEmpty {
                    sectionTitle(running.isEmpty ? "Profiles" : "Not Running", count: idle.count)
                    ForEach(idle) { row($0) }
                }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 6)
        }
        .frame(maxHeight: 420)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func sectionTitle(_ title: String, count: Int?) -> some View {
        HStack {
            Text(title.uppercased())
            Spacer()
            if let count { Text("\(count)") }
        }
        .font(.system(size: 10, weight: .semibold))
        .tracking(0.4)
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 10)
        .padding(.top, 6)
        .padding(.bottom, 3)
    }

    private func row(_ p: Profile) -> some View {
        MenuProfileRow(profile: p,
                       type: store.type(of: p),
                       running: store.isRunning(p),
                       busy: store.isBusy(p),
                       signIn: store.signInState(p),
                       outdated: store.isOutdated(p))
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 8) {
            Button {
                MenuBarPanel.close()
                QuickSwitcher.shared.show()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "command")
                    Text("Quick Switch")
                    Text(store.shortcuts.combo(for: .quickSwitch)?.display ?? "⌘K")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.15)))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(FooterButtonStyle())

            Spacer()

            if let version = store.claudeVersion {
                Text("Claude \(version)")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Menu {
                Button("Quit All Profiles…") {
                    MenuBarPanel.close()
                    store.quitAll()
                }
                .disabled(store.running.isEmpty)
                Divider()
                Button("Quit \(AppInfo.productName)") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "power")
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Quit")
        }
        .font(.system(size: 12))
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func showMain() {
        MenuBarPanel.close()
        openWindow(id: "main")
        NSApp.activate(ignoringOtherApps: true)
    }
}

// MARK: - Row

private struct MenuProfileRow: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.openWindow) private var openWindow
    let profile: Profile
    let type: ProfileType?
    let running: Bool
    let busy: Bool
    let signIn: SignIn.State
    let outdated: Bool
    @State private var hovering = false

    private var limits: PlanLimits? { store.limitsEnabled ? store.limits[profile.id] : nil }

    var body: some View {
        // The row is one button (click = launch or bring forward); the hover
        // actions sit on top of its trailing edge as separate buttons.
        ZStack(alignment: .trailing) {
            Button(action: open) {
                HStack(spacing: 10) {
                    ProfileIcon(color: profile.color, running: running, busy: busy, size: 32)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(profile.displayName)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                            if let type {
                                Image(systemName: type.symbol)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(type.profileColor.swatch)
                                    .help(type.name)
                            }
                            if store.opensAtLogin(profile) {
                                Image(systemName: "power")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.tertiary)
                                    .help("Opens at login")
                            }
                            if limits != nil, let key = store.globalShortcut(of: profile) {
                                Text(key)
                                    .font(.system(size: 10, weight: .medium, design: .rounded))
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        status
                    }
                    Spacer(minLength: 6)
                    if let limits {
                        LimitLines(limits: limits, spacing: 3, resetWidth: 58)
                            .frame(width: 152)
                            .opacity(hovering ? 0 : 1)
                    } else if !hovering, let key = store.globalShortcut(of: profile) {
                        Text(key)
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(.tertiary)
                    }
                }
                .padding(.horizontal, 8)
                .frame(height: 48)
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(hovering ? Color.primary.opacity(0.07) : .clear)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(running ? "Bring \(profile.displayName) to the front" : "Launch \(profile.displayName)")
            .accessibilityLabel(profile.displayName)
            .accessibilityValue(accessibilityStatus)
            .accessibilityHint(running ? "Brings it to the front" : "Launches it")

            if hovering && !busy {
                actions
                    .padding(.trailing, 6)
                    .transition(.opacity)
            }
        }
        .onHover { h in withAnimation(.easeOut(duration: 0.1)) { hovering = h } }
        .contextMenu { menuItems }
        .accessibilityAction(named: "New Chat") { store.perform(.newChat, in: profile) }
        .accessibilityAction(named: "New Code Session") { store.perform(.newCodeSession, in: profile) }
    }

    private var accessibilityStatus: String {
        var parts = [running ? "Running" : "Not running"]
        if signIn == .signedOut { parts.append("not signed in") }
        if signIn == .signedIn { parts.append("signed in") }
        return parts.joined(separator: ", ")
    }

    private var status: some View {
        HStack(spacing: 4) {
            if busy {
                Text("Working…")
            } else if signIn == .signedOut {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange)
                Text("Not signed in").foregroundStyle(.orange)
            } else if running {
                Text("Running")
                if let email = store.account(of: profile)?.email { Text("· \(email)").truncationMode(.middle) }
                else if signIn == .signedIn { Text("· Signed in") }
            } else if outdated {
                Image(systemName: "arrow.down.circle").foregroundStyle(Color.accentColor)
                Text("Updates on launch")
            } else {
                Text(RelativeTime.lastUsed(profile.lastUsed))
            }
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }

    private var actions: some View {
        HStack(spacing: 2) {
            RowButton(symbol: ProfileStore.ClaudeAction.newChat.symbol, help: "New Chat in \(profile.displayName)") {
                MenuBarPanel.close()
                store.perform(.newChat, in: profile)
            }
            RowButton(symbol: ProfileStore.ClaudeAction.newCodeSession.symbol,
                      help: "New Code Session in \(profile.displayName)") {
                MenuBarPanel.close()
                store.perform(.newCodeSession, in: profile)
            }
            // No hover Quit: quitting re-sorts the list, which slides the next
            // row (and its own buttons) under the pointer. Quit stays in the
            // menu, where it takes a deliberate choice.
            Menu { menuItems } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("More")
        }
    }

    @ViewBuilder
    private var menuItems: some View {
        Button(running ? "Bring to Front" : "Launch") { open() }
        if running {
            Button("Quit") { store.quit(profile) }
            Button("Quit Others") { store.quitOthers(profile) }
        }
        Divider()
        ForEach(ProfileStore.ClaudeAction.allCases, id: \.self) { action in
            Button {
                MenuBarPanel.close()
                store.perform(action, in: profile)
            } label: {
                Label(action.title, systemImage: action.symbol)
            }
        }
        Divider()
        Menu("Color") {
            Picker("Color", selection: Binding(get: { profile.color }, set: { store.setColor(profile, $0) })) {
                ForEach(ProfileColor.palette) { c in
                    Label { Text(c.title) } icon: { Image(nsImage: IconFactory.menuIcon(for: c)) }
                        .tag(c)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        Menu("Type") {
            Picker("Type", selection: Binding(
                get: { type?.id ?? "" },
                set: { id in store.setType(profile, store.types.first { $0.id == id }) })) {
                Text("None").tag("")
                ForEach(store.types) { t in
                    Label(t.name, systemImage: t.symbol).tag(t.id)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
        if !profile.isDefault {
            Button("Edit…") {
                MenuBarPanel.close()
                openWindow(id: "main")
                NSApp.activate(ignoringOtherApps: true)
                store.requestEdit(profile)
            }
        }
        Button("Details…") {
            MenuBarPanel.close()
            openWindow(id: "main")
            NSApp.activate(ignoringOtherApps: true)
            store.requestDetails(profile)
        }
        Toggle("Open at Login", isOn: Binding(get: { store.opensAtLogin(profile) },
                                              set: { store.setOpensAtLogin(profile, $0) }))
        Divider()
        Button("Show Data Folder in Finder") { store.reveal(profile) }
        Button("Copy Terminal Command") { store.copyLaunchCommand(profile) }
    }

    private func open() {
        MenuBarPanel.close()
        store.launch(profile)
    }
}

// MARK: - Pieces

private struct RecentSessionRow: View {
    @EnvironmentObject private var store: ProfileStore
    let session: SessionStat
    @State private var hovering = false

    var body: some View {
        let profile = store.profiles.first { $0.id == session.profileID }
        let live = Date().timeIntervalSince1970 - session.end < 5 * 60
        Button {
            MenuBarPanel.close()
            store.openSession(session)
        } label: {
            HStack(spacing: 9) {
                Circle().fill((profile?.color ?? .orange).swatch).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 1) {
                    Text(session.title).font(.system(size: 12, weight: .medium)).lineLimit(1)
                    Text("\(session.project) · \(profile?.displayName ?? "") · \(live ? "active now" : Date(timeIntervalSince1970: session.end).formatted(.relative(presentation: .named)))")
                        .font(.system(size: 10.5)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "arrow.up.forward.app")
                    .font(.system(size: 11))
                    .foregroundStyle(hovering ? .secondary : .tertiary)
            }
            .padding(.horizontal, 8)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 7).fill(hovering ? Color.primary.opacity(0.07) : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help("Continue in \(profile?.displayName ?? "its profile")")
        .accessibilityLabel("Continue \(session.title) in \(profile?.displayName ?? "its profile")")
    }
}

private struct Notice: View {
    let symbol: String
    let tint: Color
    let text: String
    let action: String?
    let perform: (() -> Void)?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.system(size: 11.5)).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if let action, let perform {
                Button(action) { MenuBarPanel.close(); perform() }
                    .controlSize(.small)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(tint.opacity(0.1)))
        .padding(.horizontal, 12)
        .padding(.bottom, 8)
    }
}

private struct HeaderIcon: View {
    let symbol: String
    @State private var hovering = false

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 13, weight: .medium))
            .foregroundStyle(hovering ? .primary : .secondary)
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.primary.opacity(0.08) : .clear))
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

private struct HeaderButton: View {
    let symbol: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { HeaderIcon(symbol: symbol) }
            .buttonStyle(.plain)
            .help(help)
            .accessibilityLabel(help)
    }
}

private struct RowButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 24, height: 24)
                .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.primary.opacity(0.1) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct FooterButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        FooterButton(configuration: configuration)
    }

    private struct FooterButton: View {
        let configuration: Configuration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : hovering ? 0.07 : 0)))
                .onHover { hovering = $0 }
        }
    }
}

/// The menu bar panel stays open after a click; actions that move on to
/// another window close it.
enum MenuBarPanel {
    /// Opens the panel as if the menu bar icon was clicked
    /// (claudeprofiles://menu, handy from Shortcuts or Raycast).
    static func open() {
        // Opened from a link while another app is in front, the panel would
        // close again at once without this.
        NSApp.activate(ignoringOtherApps: true)
        guard !isOpen else { return }
        statusButton()?.performClick(nil)
    }

    /// Closes the panel the same way a click on the menu bar icon does.
    /// Hiding its window directly leaves SwiftUI thinking it's still open, and
    /// the next click on the icon then does nothing.
    static func close() {
        guard isOpen else { return }
        statusButton()?.performClick(nil)
    }

    private static var isOpen: Bool {
        NSApp.windows.contains { $0.isVisible && String(describing: Swift.type(of: $0)).contains("MenuBarExtra") }
    }

    private static func statusButton() -> NSStatusBarButton? {
        for window in NSApp.windows where String(describing: Swift.type(of: window)).contains("NSStatusBarWindow") {
            if let button = findButton(in: window.contentView) { return button }
        }
        return nil
    }

    private static func findButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for sub in view.subviews { if let b = findButton(in: sub) { return b } }
        return nil
    }
}
