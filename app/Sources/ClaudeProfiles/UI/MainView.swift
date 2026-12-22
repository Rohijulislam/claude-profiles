import AppKit
import SwiftUI

enum EditorMode: Identifiable {
    case create(ProfileType?)
    case edit(Profile)

    var id: String {
        switch self {
        case .create(let t): return "new-\(t?.id ?? "")"
        case .edit(let p): return "edit-\(p.id)"
        }
    }
}

enum SidebarItem: Hashable {
    case all, running, untyped, activity, inbox, schedules, prompts, identity
    case type(String)
}

enum ViewMode: String { case grid, list }

enum SortOrder: String, CaseIterable, Identifiable {
    case custom, recent, name, created
    var id: String { rawValue }
    var title: String {
        switch self {
        case .custom: return "My Order (drag to arrange)"
        case .recent: return "Recently Used"
        case .name: return "Name"
        case .created: return "Date Created"
        }
    }
}

struct MainView: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.openWindow) private var openWindow
    @State private var selection: SidebarItem? = .all
    @State private var editor: EditorMode?
    @State private var removing: Profile?
    @State private var wiping: Profile?
    @State private var search = ""

    var body: some View {
        NavigationSplitView {
            Sidebar(selection: $selection, newType: { store.presentTypeManager = true })
                .navigationSplitViewColumnWidth(min: 200, ideal: 220, max: 280)
        } detail: {
            if selection == .activity {
                ActivityView()
            } else if selection == .inbox {
                InboxView()
            } else if selection == .schedules {
                SchedulesView()
            } else if selection == .prompts {
                PromptsView()
            } else if selection == .identity {
                IdentityView()
            } else {
                ProfilesPane(selection: selection ?? .all, search: $search,
                             editor: $editor, removing: $removing)
            }
        }
        .navigationTitle(AppInfo.productName)
        .frame(minWidth: 860, minHeight: 560)
        .sheet(item: $editor) { mode in
            ProfileEditor(mode: mode).environmentObject(store)
        }
        .sheet(isPresented: $store.presentTypeManager) {
            TypeManagerSheet().environmentObject(store)
        }
        .sheet(item: $store.detailsRequest) { p in
            ProfileDetails(profileID: p.id).environmentObject(store)
        }
        .alert("Done", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("OK") { store.notice = nil }
        } message: {
            Text(store.notice ?? "")
        }
        .confirmationDialog("Remove “\(removing?.displayName ?? "")”?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            presenting: removing) { p in
            Button("Remove, Keep Data") { store.remove(p, deleteData: false) }
            Button("Remove and Delete Data…", role: .destructive) { wiping = p }
            Button("Cancel", role: .cancel) {}
        } message: { p in
            Text("“Keep Data” removes the app copy and the Spotlight launcher. The login, chats and settings stay in \(p.dataDir.lastPathComponent), and you can adopt the folder again later.")
        }
        .alert("Move all data for “\(wiping?.displayName ?? "")” to the Trash?",
               isPresented: Binding(get: { wiping != nil }, set: { if !$0 { wiping = nil } }),
               presenting: wiping) { p in
            Button("Move to Trash", role: .destructive) { store.remove(p, deleteData: true) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its login, chats, settings and Claude Code configuration go to the Trash. You can restore them from there until you empty it.")
        }
        .alert("Something went wrong",
               isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("OK") {}
        } message: {
            Text(store.errorMessage ?? "")
        }
        .onChange(of: store.presentNewProfile) { show in
            guard show else { return }
            store.presentNewProfile = false
            if case .type(let id) = selection, let t = store.types.first(where: { $0.id == id }) {
                editor = .create(t)
            } else {
                editor = .create(nil)
            }
        }
        .sheet(isPresented: $store.presentShortcuts) {
            ShortcutsSheet().environmentObject(store)
        }
        .onChange(of: store.sidebarRequest) { item in
            guard let item else { return }
            store.sidebarRequest = nil
            selection = item
        }
        .onChange(of: store.editRequest) { p in
            guard let p else { return }
            store.editRequest = nil
            editor = .edit(p)
        }
        .onAppear {
            store.reload()
            store.openMainWindow = { [openWindow] in openWindow(id: "main") }
        }
    }
}

// MARK: - Sidebar

private struct Sidebar: View {
    @EnvironmentObject private var store: ProfileStore
    @Binding var selection: SidebarItem?
    let newType: () -> Void

    var body: some View {
        let untyped = store.profiles.filter { !$0.isDefault && store.type(of: $0) == nil }.count
        List(selection: $selection) {
            Section {
                Label("Inbox", systemImage: store.attentionCount > 0 ? "tray.full.fill" : "tray")
                    .badge(store.attentionCount)
                    .tag(SidebarItem.inbox)
                Label("Schedules", systemImage: "calendar.badge.clock")
                    .badge(store.runningCount > 0 ? Text("\(store.runningCount) running") : Text(store.schedules.filter(\.enabled).isEmpty ? "" : "\(store.schedules.filter(\.enabled).count)"))
                    .tag(SidebarItem.schedules)
                Label("Prompts", systemImage: "bookmark")
                    .badge(store.prompts.count)
                    .tag(SidebarItem.prompts)
                Label("Git Identity", systemImage: "person.text.rectangle")
                    .badge(store.wrongIdentities.count)
                    .tag(SidebarItem.identity)
                Label("All Profiles", systemImage: "square.grid.2x2")
                    .badge(store.profiles.count)
                    .tag(SidebarItem.all)
                Label("Running", systemImage: "play.circle")
                    .badge(store.running.count)
                    .tag(SidebarItem.running)
                Label("Activity", systemImage: "chart.bar.xaxis")
                    .badge(Text(store.todayTotal >= 60 ? store.todayTotal.durationString : ""))
                    .tag(SidebarItem.activity)
            }
            Section {
                ForEach(store.types) { t in
                    Label {
                        Text(t.name)
                    } icon: {
                        TypeGlyph(symbol: t.symbol, color: t.profileColor, size: 18)
                    }
                    .badge(store.count(of: t))
                    .tag(SidebarItem.type(t.id))
                    .contextMenu {
                        Button("New \(t.name) Profile…") {
                            selection = .type(t.id)
                            store.presentNewProfile = true
                        }
                        Button("Manage Types…", action: newType)
                    }
                }
                if untyped > 0 {
                    Label("No Type", systemImage: "circle.dashed")
                        .badge(untyped)
                        .tag(SidebarItem.untyped)
                }
            } header: {
                HStack {
                    Text("Types")
                    Spacer()
                    Button(action: newType) {
                        Image(systemName: "plus")
                    }
                    .buttonStyle(.borderless)
                    .help("Manage profile types")
                }
            }
        }
        .listStyle(.sidebar)
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider()
            Button {
                QuickSwitcher.shared.show()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.horizontal.circle.fill").foregroundStyle(Color.accentColor)
                    Text("Quick Switch")
                    Spacer()
                    Text(store.shortcuts.combo(for: .quickSwitch)?.display ?? "⌘K")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.12)))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 14)
            .padding(.bottom, 12)
        }
        .font(.system(size: 12))
    }
}

// MARK: - Detail

private struct ProfilesPane: View {
    @EnvironmentObject private var store: ProfileStore
    let selection: SidebarItem
    @Binding var search: String
    @Binding var editor: EditorMode?
    @Binding var removing: Profile?
    @AppStorage("viewMode") private var viewMode = ViewMode.grid
    @AppStorage("sortOrder") private var sortOrder = SortOrder.recent
    @AppStorage(SettingKey.dismissedSignInTip) private var dismissedTip = false
    @AppStorage("dismissedSpaceTip") private var dismissedSpaceTip = false
    @AppStorage(SettingKey.dismissedLimitsTip) private var dismissedLimitsTip = false
    @State private var dragging: String?
    @StateObject private var nav = GridNav()
    @State private var keyMonitor: Any?

    /// The add card shows wherever a new profile makes sense.
    private var showNewCard: Bool {
        selection != .running && search.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private var selectedType: ProfileType? {
        if case .type(let id) = selection { return store.types.first { $0.id == id } }
        return nil
    }

    private var newProfileTitle: String { selectedType.map { "New \($0.name) Profile" } ?? "New Profile" }
    private var newProfileTint: Color { selectedType?.profileColor.swatch ?? .accentColor }

    // MARK: Keyboard

    /// Arrow keys move the selection, ↩ opens it, Space shows details, esc
    /// clears it. Only in this window, never while typing or in a sheet.
    private func installKeys() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [nav, store] event in
            guard let window = event.window, window.identifier?.rawValue.hasPrefix("main") == true,
                  window.attachedSheet == nil, !(window.firstResponder is NSText),
                  event.modifierFlags.intersection([.command, .control, .option]).isEmpty
            else { return event }
            switch event.keyCode {
            case 123: store.selectedID = nav.step(from: store.selectedID, by: -1)
            case 124: store.selectedID = nav.step(from: store.selectedID, by: 1)
            case 125: store.selectedID = nav.step(from: store.selectedID, by: nav.columns)
            case 126: store.selectedID = nav.step(from: store.selectedID, by: -nav.columns)
            case 36, 76:
                guard let p = store.selectedProfile else { return event }
                store.launch(p)
            case 49:
                guard let p = store.selectedProfile else { return event }
                store.requestDetails(p)
            case 53:
                guard store.selectedID != nil else { return event }
                store.selectedID = nil
            default:
                return event
            }
            return nil
        }
    }

    private func removeKeys() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }

    /// A drag changed the visible order: save it and switch to "My Order".
    private func arrange(_ visible: [String]) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            store.setOrder(ProfileOrder.merge(visible, into: store.profiles.map(\.id)))
            sortOrder = .custom
        }
    }

    private let columns = [GridItem(.adaptive(minimum: 220, maximum: 300), spacing: 16)]

    private var title: String {
        switch selection {
        case .all: return "All Profiles"
        case .running: return "Running"
        case .untyped: return "No Type"
        case .activity: return "Activity"
        case .inbox: return "Inbox"
        case .schedules: return "Schedules"
        case .prompts: return "Prompts"
        case .identity: return "Git Identity"
        case .type(let id): return store.types.first { $0.id == id }?.name ?? "Profiles"
        }
    }

    private var visible: [Profile] {
        var list = store.profiles
        switch selection {
        case .all: break
        case .running: list = list.filter { store.isRunning($0) }
        case .untyped: list = list.filter { !$0.isDefault && store.type(of: $0) == nil }
        case .activity, .inbox, .schedules, .prompts, .identity: break
        case .type(let id): list = list.filter { store.type(of: $0)?.id == id }
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty {
            list = list.filter { p in
                p.displayName.localizedCaseInsensitiveContains(q)
                    || p.note.localizedCaseInsensitiveContains(q)
                    || (store.type(of: p)?.name.localizedCaseInsensitiveContains(q) ?? false)
            }
        }
        switch sortOrder {
        case .custom:
            break   // the store keeps profiles in your arrangement
        case .name:
            list.sort { $0.displayName.localizedStandardCompare($1.displayName) == .orderedAscending }
        case .recent:
            list.sort { ($0.lastUsed ?? .distantPast) > ($1.lastUsed ?? .distantPast) }
        case .created:
            list.sort { ($0.createdAt ?? .distantPast) > ($1.createdAt ?? .distantPast) }
        }
        return list
    }

    var body: some View {
        let items = visible
        let _ = nav.update(ids: items.map(\.id), list: viewMode == .list)
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(items)
                callouts
                if items.isEmpty && !showNewCard {
                    empty
                } else if viewMode == .list {
                    ProfileTable(profiles: items, edit: { editor = .edit($0) }, remove: { removing = $0 },
                                 newProfile: showNewCard ? newProfileTitle : nil,
                                 onNew: { store.presentNewProfile = true })
                } else {
                    LazyVGrid(columns: columns, spacing: 16) {
                        ForEach(items) { p in
                            ProfileCard(profile: p,
                                        type: store.type(of: p),
                                        running: store.isRunning(p),
                                        busy: store.isBusy(p),
                                        outdated: store.isOutdated(p),
                                        signedOut: store.isSignedOut(p),
                                        account: store.account(of: p),
                                        memory: store.usage(of: p)?.memory,
                                        selected: store.selectedID == p.id,
                                        showsLimits: store.limitsEnabled,
                                        limits: store.limits[p.id],
                                        limitsNote: store.limitsNote(of: p),
                                        actions: actions(for: p))
                                .equatable()
                                .id(p.id)
                                .opacity(dragging == p.id ? 0.35 : 1)
                                .onDrag {
                                    dragging = p.id
                                    return NSItemProvider(object: p.id as NSString)
                                }
                                .onDrop(of: [.text], delegate: ReorderDropDelegate(
                                    target: p.id, dragging: $dragging, current: items.map(\.id), commit: arrange))
                        }
                        if showNewCard {
                            NewProfileCard(title: newProfileTitle, tint: newProfileTint,
                                           height: store.limitsEnabled ? ProfileCard.heightWithLimits : ProfileCard.height) {
                                store.presentNewProfile = true
                            }
                        }
                    }
                    .background(GeometryReader { geo in
                        Color.clear
                            .onAppear { nav.width = geo.size.width }
                            .onChange(of: geo.size.width) { nav.width = $0 }
                    })
                    .onDrop(of: [.text], isTargeted: nil) { _ in
                        dragging = nil
                        return true
                    }
                    .onChange(of: dragging) { id in
                        guard id != nil else { return }
                        // SwiftUI doesn't say when a drag is cancelled (dropped
                        // outside the grid); clear it once the button is up.
                        Timer.scheduledTimer(withTimeInterval: 0.3, repeats: true) { timer in
                            if NSEvent.pressedMouseButtons & 1 == 0 {
                                timer.invalidate()
                                DispatchQueue.main.async { dragging = nil }
                            }
                        }
                    }
                }
            }
            .padding(24)
            .animation(.easeOut(duration: 0.18), value: viewMode)
        }
        .onChange(of: store.selectedID) { id in
            guard let id else { return }
            withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) }
        }
        }
        .onAppear(perform: installKeys)
        .onDisappear(perform: removeKeys)
        .background(Color(nsColor: .windowBackgroundColor))
        .searchable(text: $search, placement: .toolbar, prompt: "Search profiles")
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Picker("View", selection: $viewMode) {
                    Image(systemName: "square.grid.2x2").tag(ViewMode.grid)
                    Image(systemName: "list.bullet").tag(ViewMode.list)
                }
                .pickerStyle(.segmented)
                .help("Grid or list")
                Menu {
                    Picker("Sort By", selection: $sortOrder) {
                        ForEach(SortOrder.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.inline)
                    if sortOrder == .custom {
                        Divider()
                        Button("Reset Arrangement") { store.resetOrder() }
                    }
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .help("Sort")
                Button {
                    store.presentNewProfile = true
                } label: {
                    Label("New Profile", systemImage: "plus")
                }
                .help("New profile (⌘N)")
            }
        }
    }

    private func header(_ items: [Profile]) -> some View {
        let running = items.filter { store.isRunning($0) }.count
        return HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(title).font(.system(size: 24, weight: .bold))
            Text("\(items.count) profile\(items.count == 1 ? "" : "s")\(running > 0 ? " · \(running) running" : "")")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
            Spacer()
            if let v = store.claudeVersion {
                Text("Claude \(v)").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
    }

    private func actions(for p: Profile) -> CardActions {
        CardActions(
            launch: { store.launch(p) },
            quit: { store.quit(p) },
            edit: { editor = .edit(p) },
            setColor: { store.setColor(p, $0) },
            setType: { store.setType(p, $0) },
            types: { store.types },
            reveal: { store.reveal(p) },
            revealConfig: { store.revealCodeConfig(p) },
            copyCommand: { store.copyLaunchCommand(p) },
            remove: { removing = p },
            details: { store.requestDetails(p) },
            quitOthers: { store.quitOthers(p) },
            select: { store.selectedID = p.id })
    }

    @ViewBuilder
    private var callouts: some View {
        if let progress = store.reclaimProgress {
            Callout(icon: "internaldrive", tint: .accentColor,
                    title: "Freeing up disk space… \(Int(progress * 100))%",
                    message: "Sharing identical Claude VM files between profiles. Your profiles reopen when it's done.") {
                ProgressView(value: progress).frame(width: 120)
            }
        } else if store.profiles.count > 1 && store.vmEstimate.reclaimable >= 1 << 30 && !dismissedSpaceTip {
            Callout(icon: "sparkles", tint: .accentColor,
                    title: "Free up to \(store.vmEstimate.reclaimable.byteString)",
                    message: "Every profile keeps its own copy of Claude's virtual machine. Identical files can share disk space, and each profile still keeps its own copy.") {
                Button("Free Up…") { store.reclaimSpace() }
                Button("Not Now") { dismissedSpaceTip = true }
            }
        }
        ForEach(store.profiles.filter { store.inMainApp.contains($0.id) }) { p in
            Callout(icon: "exclamationmark.triangle.fill", tint: .orange,
                    title: "\(p.displayName) is running inside the main Claude app",
                    message: "It was opened with Claude.app --args --user-data-dir, so the Claude icon in the Dock and Spotlight bring up \(p.displayName) instead of Default. Reopen it in its own app: same account, chats and sessions.") {
                Button("Reopen in Own App") { store.moveToOwnApp(p) }
                    .buttonStyle(.borderedProminent)
            }
        }
        if store.claudeVersion == nil {
            Callout(icon: "exclamationmark.triangle.fill", tint: .orange,
                    title: "Claude Desktop isn't installed",
                    message: "Install it in Applications, or point this app at it.") {
                Button("Download") { NSWorkspace.shared.open(URL(string: "https://claude.ai/download")!) }
                Button("Choose…") { store.chooseClaudeApp() }
            }
        }
        if !store.unmanaged.isEmpty {
            Callout(icon: "tray.and.arrow.down.fill", tint: .accentColor,
                    title: "Existing Claude data found",
                    message: "\(store.unmanaged.map { Paths.dataPrefix + $0 }.joined(separator: ", ")) isn't a profile yet. Adopting keeps its login and chats.") {
                ForEach(store.unmanaged, id: \.self) { slug in
                    Button("Adopt \(slug)") { store.adopt(slug) }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        if !store.limitsEnabled && !dismissedLimitsTip {
            Callout(icon: "gauge.with.needle", tint: .teal,
                    title: "Know when each account's limits reset",
                    message: LimitsCopy.pitch + " macOS asks once for access to Claude's sign-in.") {
                Button("Show Limits") { store.setLimitsEnabled(true) }
                    .buttonStyle(.borderedProminent)
                Button("Not Now") { dismissedLimitsTip = true }
            }
        }
        if let denied = store.profiles.first(where: { store.limitProblem(of: $0) == .accessDenied }), store.limitsEnabled {
            Callout(icon: "lock.fill", tint: .orange,
                    title: "Limits need keychain access",
                    message: "macOS asked to let Claude Profiles read Claude's sign-in key, and it was declined. Try again and choose Always Allow, or turn limits off in Settings.") {
                Button("Try Again") { store.refreshLimits(retry: true) }
                    .buttonStyle(.borderedProminent)
                Button("Turn Off") { store.setLimitsEnabled(false) }
            }
            .id(denied.id)
        }
        if !dismissedTip && store.profiles.count > 1 && !LinkRouter.enabled {
            Callout(icon: "key.fill", tint: .purple,
                    title: "Signing in to a new profile",
                    message: "Email and SSO sign-in links go to whichever Claude started last. Turn on routing to pick the profile instead.") {
                Button("Turn On Routing") { store.setRouting(true); dismissedTip = true }
                    .buttonStyle(.borderedProminent)
                Button("Dismiss") { dismissedTip = true }
            }
        }
    }

    @ViewBuilder
    private var empty: some View {
        if !search.isEmpty {
            EmptyState(symbol: "magnifyingglass", title: "No matches",
                       message: "No profile matches “\(search)”.") { EmptyView() }
        } else if selection == .running {
            EmptyState(symbol: "moon.zzz", title: "Nothing running",
                       message: "Launch a profile and it shows up here.") { EmptyView() }
        } else {
            EmptyState(symbol: "person.crop.rectangle.stack", title: "No profiles yet",
                       message: "Create a profile for each account: its own login, chats and settings.") {
                Button {
                    store.presentNewProfile = true
                } label: {
                    Label("New Profile", systemImage: "plus")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
            }
        }
    }
}


/// What the arrow keys move through: the visible profiles and how many
/// fit in a grid row. A class so the key monitor always sees the latest.
final class GridNav: ObservableObject {
    private(set) var ids: [String] = []
    var width: CGFloat = 800
    private var isList = false

    /// Matches the grid's adaptive columns (min 220, spacing 16).
    var columns: Int { isList ? 1 : max(1, Int((width + 16) / (220 + 16))) }

    func update(ids: [String], list: Bool) {
        self.ids = ids
        isList = list
    }

    /// The id `delta` places away, clamped to the ends; from nothing, the
    /// first (or last, going back).
    func step(from current: String?, by delta: Int) -> String? {
        guard !ids.isEmpty else { return nil }
        guard let current, let i = ids.firstIndex(of: current) else { return delta < 0 ? ids.last : ids.first }
        let next = i + delta
        return ids.indices.contains(next) ? ids[next] : current
    }
}

/// ⌘F: puts the cursor in the window's search field.
enum WindowSearch {
    static func focus() {
        guard let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) else { return }
        window.makeKeyAndOrderFront(nil)
        if let field = find(in: window.contentView?.superview) { window.makeFirstResponder(field) }
    }

    private static func find(in view: NSView?) -> NSSearchField? {
        guard let view else { return nil }
        if let f = view as? NSSearchField { return f }
        for sub in view.subviews { if let f = find(in: sub) { return f } }
        return nil
    }
}
