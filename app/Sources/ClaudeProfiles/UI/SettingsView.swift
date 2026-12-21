import AppKit
import SwiftUI

struct SettingsView: View {
    /// Which tab is showing; "Customize…" in the shortcuts sheet sets it.
    @AppStorage("settingsTab") private var tab = "general"

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettings().tabItem { Label("General", systemImage: "gearshape") }.tag("general")
            KeyboardSettings().tabItem { Label("Keyboard", systemImage: "keyboard") }.tag("keyboard")
            TypeManagerView().tabItem { Label("Types", systemImage: "tag") }.tag("types")
            IntegrationSettings().tabItem { Label("Integrations", systemImage: "link") }.tag("integrations")
        }
        .frame(width: 600, height: 580)
    }
}

/// Every global shortcut, recordable; per-profile shortcuts below.
private struct KeyboardSettings: View {
    @EnvironmentObject private var store: ProfileStore
    @State private var moved: String?

    var body: some View {
        Form {
            Section {
                ForEach(ShortcutAction.globals) { action in
                    row(action)
                }
            } header: {
                Text("Anywhere on your Mac")
            } footer: {
                Text("Click a shortcut and press new keys. ⌫ clears it, esc cancels. A shortcut does one thing: taking it from another action turns that one off.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Number profiles ⌃⌥1–9 in your order", isOn: Binding(
                    get: { store.shortcuts.positional }, set: { store.setProfileShortcuts($0) }))
                ForEach(store.profiles) { p in
                    profileRow(p)
                }
            } header: {
                Text("Profiles")
            } footer: {
                Text("Give a profile its own key (say ⌃⌥W for Work) or let it take a number from its place in your order. Drag cards in the window to reorder.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let moved {
                Text(moved).font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button("Show All Shortcuts…") { store.showWindow(); store.presentShortcuts = true }
                Spacer()
                Button("Restore Defaults") { store.resetAllShortcuts(); moved = nil }
            }
        }
        .formStyle(.grouped)
    }

    private func row(_ action: ShortcutAction) -> some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(action.title)
                Text(action.detail).font(.caption).foregroundStyle(.secondary)
                if store.shortcutFailures.contains(action.key) {
                    Label("Another app uses this shortcut. Pick a different one.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            ShortcutRecorder(combo: store.shortcuts.combo(for: action), placeholder: "None") { combo in
                record(combo, for: action)
            }
            resetButton(action)
        }
    }

    private func profileRow(_ p: Profile) -> some View {
        let effective = store.shortcuts.effective(for: p, profiles: store.profiles)
        return HStack(spacing: 10) {
            Image(nsImage: IconFactory.menuIcon(for: p.color))
            VStack(alignment: .leading, spacing: 2) {
                Text(p.displayName)
                if effective?.positional == true {
                    Text("By position").font(.caption).foregroundStyle(.secondary)
                }
                if store.shortcutFailures.contains(ShortcutAction.profile(p.id).key) {
                    Label("Another app uses this shortcut.", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            ShortcutRecorder(combo: effective?.combo, inherited: effective?.positional == true, placeholder: "None") { combo in
                record(combo, for: .profile(p.id))
            }
            resetButton(.profile(p.id))
        }
    }

    @ViewBuilder
    private func resetButton(_ action: ShortcutAction) -> some View {
        Button {
            store.resetShortcut(action)
            moved = nil
        } label: {
            Image(systemName: "arrow.uturn.backward")
        }
        .buttonStyle(.borderless)
        .help(action.defaultCombo.map { "Back to \($0.display)" } ?? "Back to the default")
        .opacity(store.shortcuts.isCustomized(action) ? 1 : 0)
        .disabled(!store.shortcuts.isCustomized(action))
        .accessibilityLabel("Restore default shortcut")
    }

    private func record(_ combo: KeyCombo?, for action: ShortcutAction) {
        if let taken = store.setShortcut(combo, for: action), let combo {
            let name: String
            if case .profile(let id) = taken { name = store.profiles.first { $0.id == id }?.displayName ?? "a profile" }
            else { name = taken.title }
            moved = "\(combo.display) moved here from “\(name)”, which now has no shortcut."
        } else {
            moved = nil
        }
    }
}

private struct GeneralSettings: View {
    @EnvironmentObject private var store: ProfileStore
    @AppStorage(SettingKey.showMenuBar) private var showMenuBar = true
    @AppStorage(SettingKey.watchdog) private var watchdog = true
    @AppStorage(SettingKey.alertFinished) private var alertFinished = true
    @AppStorage(SettingKey.alertsInFront) private var alertsInFront = false
    @State private var openAtLogin = LoginItem.isEnabled
    @State private var loginError: String?

    var body: some View {
        Form {
            Section {
                Toggle("Open at login", isOn: Binding(get: { openAtLogin }, set: { on in
                    do { try LoginItem.set(on); loginError = nil } catch { loginError = error.localizedDescription }
                    openAtLogin = LoginItem.isEnabled
                }))
                if let loginError {
                    Text(loginError).font(.caption).foregroundStyle(.red)
                }
                Toggle("Show in the menu bar", isOn: $showMenuBar)
                LabeledContent("Keyboard shortcuts") {
                    Text("See the Keyboard tab").foregroundStyle(.secondary)
                }
            }
            Section {
                Toggle("Notify me when a session needs me", isOn: Binding(get: { store.agentAlertsOn },
                                                                         set: { store.setAgentAlerts($0) }))
                Toggle("Also when a session finishes", isOn: $alertFinished)
                    .disabled(!store.agentAlertsOn)
                Toggle("Even when that Claude is in front", isOn: $alertsInFront)
                    .disabled(!store.agentAlertsOn)
            } header: {
                Text("Agent Inbox")
            } footer: {
                Text("The Inbox follows every Claude Code session in every profile: what's working, what's waiting on your answer and what's done. Alerts say what Claude is asking; clicking one opens that session in its account.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Show 5-hour and weekly limits", isOn: Binding(get: { store.limitsEnabled },
                                                                      set: { store.setLimitsEnabled($0) }))
                if store.limitsEnabled {
                    LabeledContent("Status") {
                        LimitsFreshness(fetchedAt: store.limitsUpdated)
                    }
                }
            } header: {
                Text("Plan limits")
            } footer: {
                Text(LimitsCopy.pitch + " Refreshed every 5 minutes. " + LimitsCopy.privacy)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                ForEach(store.profiles) { p in
                    Toggle(isOn: Binding(get: { store.opensAtLogin(p) }, set: { store.setOpensAtLogin(p, $0) })) {
                        Label {
                            Text(p.displayName)
                        } icon: {
                            Image(nsImage: IconFactory.menuIcon(for: p.color))
                        }
                    }
                }
            } header: {
                Text("Open at login")
            } footer: {
                Text(openAtLogin ? "These profiles open by themselves after you log in."
                                 : "Turn on “Open at login” above so these can open after you log in.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Keep profiles on their own account after Claude updates", isOn: $watchdog)
                Text("Claude's updater relaunches a profile without its settings, which would open the default account. While this app runs, it quits that window and reopens the right profile. Works best with “Open at login”.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Claude Desktop") {
                LabeledContent("App") {
                    Text(Paths.claudeApp?.path ?? "Not found")
                        .foregroundStyle(Paths.claudeApp == nil ? .red : .secondary)
                        .textSelection(.enabled)
                }
                LabeledContent("Version") { Text(store.claudeVersion ?? "—").foregroundStyle(.secondary) }
                HStack {
                    Button("Choose…") { store.chooseClaudeApp() }
                    Button("Use Default Location") { store.resetClaudeApp() }
                }
            }
        }
        .formStyle(.grouped)
    }
}

private struct IntegrationSettings: View {
    @EnvironmentObject private var store: ProfileStore
    @State private var launchers = Launchers.enabled
    @State private var routing = LinkRouter.enabled

    private var cliCommand: String {
        "sudo ln -sf \"\(Paths.executable)\" /usr/local/bin/claude-profiles"
    }

    var body: some View {
        Form {
            Section {
                Toggle("Spotlight launchers", isOn: Binding(get: { launchers }, set: { launchers = $0; store.setLaunchers($0) }))
                Text("Adds “\(AppInfo.launcherPrefix) <Name>” apps to ~/Applications so each profile opens from Spotlight, Launchpad or the Dock.")
                    .font(.caption).foregroundStyle(.secondary)
                Button("Rebuild Launchers") { store.rebuildLaunchers() }
                    .disabled(!launchers)
            }
            Section {
                Toggle("Ask which profile opens claude:// links", isOn: Binding(get: { routing }, set: { routing = $0; store.setRouting($0) }))
                Text("Email, Google and SSO sign-in finish by opening a claude:// link, which macOS gives to whichever Claude started last. With this on, you pick the profile. Turning it off hands links back to Claude.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Command line") {
                Text("The app doubles as a command-line tool. To use it as `claude-profiles` in Terminal:")
                    .font(.caption).foregroundStyle(.secondary)
                HStack {
                    Text(cliCommand)
                        .font(.system(.caption, design: .monospaced))
                        .textSelection(.enabled)
                        .lineLimit(2)
                    Spacer()
                    Button("Copy") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(cliCommand, forType: .string)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
