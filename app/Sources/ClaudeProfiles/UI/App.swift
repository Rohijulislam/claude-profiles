import AppKit
import SwiftUI

struct ClaudeProfilesApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var store = ProfileStore.shared
    @AppStorage(SettingKey.showMenuBar) private var showMenuBar = true
    @AppStorage("viewMode") private var viewMode = ViewMode.grid

    var body: some Scene {
        Window(AppInfo.productName, id: "main") {
            MainView()
                .environmentObject(store)
        }
        .defaultSize(width: 1040, height: 680)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Profile…") { store.presentNewProfile = true }
                    .keyboardShortcut("n")
                Button("New Saved Prompt…") { store.editPrompt(SavedPrompt(title: "", text: "")) }
                    .keyboardShortcut("n", modifiers: [.command, .option])
            }
            CommandGroup(after: .textEditing) {
                Button("Find…") { WindowSearch.focus() }
                    .keyboardShortcut("f")
            }
            CommandGroup(before: .sidebar) {
                Button("Inbox") { store.showWindow(.inbox) }
                    .keyboardShortcut("i", modifiers: [.command, .shift])
                Button("Schedules") { store.showWindow(.schedules) }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                Button("Prompts") { store.showWindow(.prompts) }
                    .keyboardShortcut("p", modifiers: [.command, .shift])
                Button("All Profiles") { store.showWindow(.all) }
                    .keyboardShortcut("0")
                Button("Running") { store.showWindow(.running) }
                    .keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Activity") { store.showWindow(.activity) }
                    .keyboardShortcut("a", modifiers: [.command, .shift])
                Button("Git Identity") { store.showWindow(.identity) }
                    .keyboardShortcut("g", modifiers: [.command, .shift])
            }
            CommandGroup(before: .sidebar) {
                Divider()
                Button("as Grid") { viewMode = .grid }
                    .keyboardShortcut("1", modifiers: [.command, .control])
                Button("as List") { viewMode = .list }
                    .keyboardShortcut("2", modifiers: [.command, .control])
                Divider()
            }
            CommandGroup(replacing: .help) {
                Button("Keyboard Shortcuts") { store.showWindow(); store.presentShortcuts = true }
                    .keyboardShortcut("/")
            }
            CommandMenu("Profiles") {
                Button("Quick Switch…") { QuickSwitcher.shared.show() }
                    .keyboardShortcut("k")
                Button("Ask Claude…") { AskBar.shared.show() }
                    .keyboardShortcut("l")
                Divider()
                Group {
                    let selected = store.selectedProfile
                    Button(selected.map { "Details for \($0.displayName)" } ?? "Details") {
                        if let p = selected { store.requestDetails(p) }
                    }
                    .keyboardShortcut("i")
                    Button(selected.map { "Edit \($0.displayName)…" } ?? "Edit…") {
                        if let p = selected { store.requestEdit(p) }
                    }
                    .keyboardShortcut("e")
                    .disabled(selected?.isDefault ?? true)
                    Button("New Chat in Selected") {
                        if let p = selected { store.perform(.newChat, in: p) }
                    }
                    .keyboardShortcut(.return, modifiers: .command)
                    Button("New Code Session in Selected") {
                        if let p = selected { store.perform(.newCodeSession, in: p) }
                    }
                    .keyboardShortcut(.return, modifiers: [.command, .option])
                    Button(selected.map { "Quit \($0.displayName)" } ?? "Quit Selected") {
                        if let p = selected { store.quit(p) }
                    }
                    .keyboardShortcut("q", modifiers: [.command, .option])
                    .disabled(selected.map { !store.isRunning($0) } ?? true)
                }
                .disabled(store.selectedProfile == nil)
                Divider()
                Button("Manage Types…") { store.presentTypeManager = true }
                    .keyboardShortcut("t", modifiers: [.command, .shift])
                Button("Open Startup Profiles") { store.launchStartupProfiles() }
                    .disabled(store.startup.isEmpty)
                Button("Free Up Disk Space…") { store.reclaimSpace() }
                    .disabled(store.vmEstimate.reclaimable == 0 || store.reclaimProgress != nil)
                Divider()
                ForEach(Array(store.profiles.prefix(9).enumerated()), id: \.element.id) { i, p in
                    Button("\(store.isRunning(p) ? "Focus" : "Launch") \(p.displayName)") { store.launch(p) }
                        .keyboardShortcut(KeyEquivalent(Character("\(i + 1)")), modifiers: .command)
                }
            }
        }

        Settings {
            SettingsView()
                .environmentObject(store)
        }

        MenuBarExtra(isInserted: $showMenuBar) {
            MenuBarContent()
                .environmentObject(store)
        } label: {
            // A count when sessions are waiting on you, so it shows from any app.
            if store.attentionCount > 0 {
                Image(nsImage: MenuBarIcon.badged(store.attentionCount))
            } else {
                Image(systemName: store.running.count > 1 ? "person.2.crop.square.stack.fill" : "person.2.crop.square.stack")
            }
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    private var atLogin = false
    private let services = ServiceProvider()

    func applicationWillFinishLaunching(_ notification: Notification) {
        atLogin = Startup.launchedAtLogin()
        // Our own handler, so a claude:// or claudeprofiles:// link never makes
        // SwiftUI open a second window.
        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(handleGetURL(_:withReply:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL))
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.servicesProvider = services
        NSUpdateDynamicServices()
        ProfileStore.shared.start()
        if atLogin { ProfileStore.shared.launchStartupProfiles() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { ProfileStore.shared.saveActivity() }
    }

    /// Closing the window keeps the app in the menu bar, so the watchdog, link
    /// routing and the Quick Switch shortcut keep working.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    @objc private func handleGetURL(_ event: NSAppleEventDescriptor, withReply reply: NSAppleEventDescriptor) {
        guard let text = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
              let url = URL(string: text) else { return }
        Task { @MainActor in ProfileStore.shared.handle(url: url) }
    }
}

/// The menu bar icon with a count, drawn as a template so it follows the
/// menu bar's light or dark look.
enum MenuBarIcon {
    static func badged(_ count: Int) -> NSImage {
        let text = count > 9 ? "9+" : "\(count)"
        let font = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .bold)
        let label = NSAttributedString(string: text, attributes: [.font: font, .foregroundColor: NSColor.black])
        let symbol = NSImage(systemSymbolName: "tray.full.fill", accessibilityDescription: "Sessions need you")?
            .withSymbolConfiguration(.init(pointSize: 14, weight: .regular)) ?? NSImage()
        let gap: CGFloat = 3
        let size = NSSize(width: symbol.size.width + gap + label.size().width, height: max(symbol.size.height, 16))
        let image = NSImage(size: size, flipped: false) { _ in
            symbol.draw(in: NSRect(x: 0, y: (size.height - symbol.size.height) / 2,
                                   width: symbol.size.width, height: symbol.size.height))
            label.draw(at: NSPoint(x: symbol.size.width + gap, y: (size.height - label.size().height) / 2))
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "\(count) Claude session\(count == 1 ? "" : "s") need you"
        return image
    }
}
