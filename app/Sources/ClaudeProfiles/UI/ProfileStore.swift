import AppKit
import Combine
import Foundation

/// UI state for the window, the menu bar and Quick Switch. All disk and
/// process work runs on a background queue through ProfileService; results
/// are published here, and only when they changed, so views don't redraw for
/// nothing and open menus aren't rebuilt under the pointer.
@MainActor
final class ProfileStore: ObservableObject {
    static let shared = ProfileStore()

    @Published private(set) var profiles: [Profile] = [Profile.main] {
        // Positional shortcuts follow the order; a new profile may get one.
        didSet { if profiles.map(\.id) != oldValue.map(\.id) { applyShortcuts() } }
    }
    @Published private(set) var types: [ProfileType] = TypeStore.all()
    @Published private(set) var running: [String: pid_t] = [:]
    @Published private(set) var unmanaged: [String] = []
    @Published private(set) var outdated: Set<String> = []
    /// Profiles running inside the main Claude.app (see RunningSnapshot.inMainApp).
    @Published private(set) var inMainApp: Set<String> = []
    @Published private(set) var busy: Set<String> = []
    /// Signed in or out, by profile id (see SignIn). Missing means unknown.
    @Published private(set) var signIn: [String: SignIn.State] = [:]
    @Published private(set) var claudeVersion: String?
    @Published var errorMessage: String?
    @Published var presentNewProfile = false
    @Published var presentTypeManager = false
    /// Set from the menu bar; the main window opens its editor for it.
    @Published var editRequest: Profile?
    /// Set from the menu bar; the main window opens the details for it.
    @Published var detailsRequest: Profile?
    /// Who each profile is signed in as (see Account).
    @Published private(set) var accounts: [String: AccountInfo] = [:]
    /// Profiles that open when you log in.
    @Published private(set) var startup: Set<String> = Startup.ids
    /// Disk use per profile; filled on demand (it walks every file).
    @Published private(set) var storage: [String: StorageReport] = [:]
    @Published private(set) var vmEstimate = VMSharing.Estimate()
    /// 0…1 while Reclaim Space runs.
    @Published private(set) var reclaimProgress: Double?
    /// A short success message for the window.
    @Published var notice: String?
    /// The profile the window's keyboard commands act on.
    @Published var selectedID: String?
    /// Set to switch the window's sidebar (from a shortcut or the menu bar).
    @Published var sidebarRequest: SidebarItem?
    @Published var presentShortcuts = false
    /// Shortcuts another app holds (action keys).
    @Published private(set) var shortcutFailures: Set<String> = []
    let shortcuts = Shortcuts()
    /// Opens the main window; set by the window itself (SwiftUI's openWindow).
    var openMainWindow: (() -> Void)?
    /// Time per profile per day; republished every 30 s, not every tick.
    @Published private(set) var activity = ActivityFile.load()
    /// Memory and CPU of each running profile.
    @Published private(set) var resources: [String: ResourceUsage] = [:]
    /// Claude Code history plus window time (see Insights).
    @Published private(set) var insights = Insights()
    /// 0…1 while history is being read for the first time.
    @Published private(set) var insightsProgress: Double?

    /// Scheduled prompts and their runs (see Schedules).
    @Published private(set) var schedules = Schedules.load()
    @Published private(set) var scheduleRuns: [ScheduleRun] = []
    /// Whether Claude Code is signed in for each profile, for unattended runs.
    @Published private(set) var cliAuth: [String: ClaudeCLI.Auth] = [:]
    @Published private(set) var cliChecked = false
    /// A run to show when its notification is clicked.
    @Published var runRequest: String?
    /// A schedule to open in the editor (from Ask Anywhere).
    @Published var scheduleDraft: ScheduledPrompt?
    private var runsStamp: Date?
    private var schedulesStamp: Date?
    private let scheduleQueue = DispatchQueue(label: "claude-profiles.schedules", qos: .utility)

    /// Prompts you saved to use again (see PromptLibrary).
    @Published private(set) var prompts = PromptLibrary.load()
    /// A prompt to open in the editor (from the menus, Ask Anywhere or Services).
    @Published var promptDraft: SavedPrompt?
    private let promptQueue = DispatchQueue(label: "claude-profiles.prompts", qos: .userInitiated)

    /// Which Git identity each project should commit with (see GitGuard).
    @Published private(set) var gitConfig = GitIdentityConfig.load()
    @Published private(set) var gitReport: GitGuard.Report?
    @Published private(set) var gitScanning = false
    private var gitScanAgain = false
    private var gitQuiet = true
    private var gitFolders: Set<String> = []
    private var lastGitScan = Date.distantPast
    private let gitQueue = DispatchQueue(label: "claude-profiles.git", qos: .utility)

    /// Every Claude Code session from every profile, newest first (see AgentInbox).
    @Published private(set) var agents: [AgentSession] = []
    /// Turns you dismissed from the Inbox; a new turn brings the session back.
    @Published private(set) var dismissedTurns = Set(UserDefaults.standard.stringArray(forKey: SettingKey.inboxDismissed) ?? [])
    @Published private(set) var agentAlertsOn = SettingKey.bool(SettingKey.agentAlerts, default: false)
    private let agentScanner = AgentInbox.Scanner()
    private let agentQueue = DispatchQueue(label: "claude-profiles.agents", qos: .utility)
    private var agentTimer: Timer?
    private var agentScanning = false
    private var agentsLoaded = false
    /// Turns that just ended, held until Claude writes its summary (or a
    /// few seconds pass) so the alert can say what's needed.
    private var pendingAlerts: [String: (change: AgentInbox.Change, since: Date)] = [:]

    /// Last known 5-hour and weekly limits per profile (see PlanLimits).
    @Published private(set) var limits: [String: PlanLimits] = LimitsFile.load()
    /// Why a profile's limits couldn't be refreshed; its last known ones still show.
    @Published private(set) var limitProblems: [String: LimitsProblem] = [:]
    @Published private(set) var limitsRefreshing = false
    @Published private(set) var limitsEnabled = SettingKey.bool(SettingKey.planLimits, default: false)
    private var limitsTimer: Timer?
    private var lastLimitsRefresh = Date.distantPast
    /// The keychain prompt was declined: don't ask again until the user does.
    private var limitsDenied = false

    private let insightsQueue = DispatchQueue(label: "claude-profiles.insights", qos: .utility)
    private var insightsRunning = false
    private var insightsTimer: Timer?

    private var activityLog = ActivityFile.load()
    private var activityTimer: Timer?
    private var lastTick = Date()
    private var lastActivitySave = Date()
    private var lastActivityPublish = Date()
    private var screenLocked = false

    private let work = DispatchQueue(label: "claude-profiles.work", qos: .userInitiated)
    private var timer: Timer?
    private var scanning = false
    private var rescanQueued = false
    private var rehoming: Set<String> = []
    private var pollCount = 0
    private var started = false
    private var observers: [NSObjectProtocol] = []

    /// The profile's limits as of `now`: a window past its reset reads empty.
    func limits(of p: Profile, at now: Date = Date()) -> PlanLimits? { limits[p.id]?.current(at: now) }
    func limitProblem(of p: Profile) -> LimitsProblem? { limitProblems[p.id] }

    /// What to show where a profile's limits would be, when there are none.
    func limitsNote(of p: Profile) -> String? {
        guard limitsEnabled, limits[p.id] == nil else { return nil }
        if let problem = limitProblems[p.id] { return problem.message }
        if signIn[p.id] == .signedOut || !FileManager.default.fileExists(atPath: p.dataDir.appendingPathComponent("Cookies").path) {
            return LimitsProblem.signedOut.message
        }
        return limitsRefreshing || !SafeStorage.hasKey ? "Checking limits…" : nil
    }

    /// The signed-in profile with the most room, for "switch to …" hints.
    func roomiest(excluding id: String? = nil, at now: Date = Date()) -> Profile? {
        profiles.filter { $0.id != id }
            .compactMap { p in limits(of: p, at: now).map { (p, $0) } }
            .filter { $0.1.blocking == nil }
            .min { $0.1.pressure < $1.1.pressure }?.0
    }

    func isRunning(_ p: Profile) -> Bool { running[p.id] != nil }
    func isBusy(_ p: Profile) -> Bool { busy.contains(p.id) }
    func isOutdated(_ p: Profile) -> Bool { outdated.contains(p.id) }
    func isSignedOut(_ p: Profile) -> Bool { signIn[p.id] == .signedOut }
    func signInState(_ p: Profile) -> SignIn.State { signIn[p.id] ?? .unknown }
    func account(of p: Profile) -> AccountInfo? { accounts[p.id] }
    func opensAtLogin(_ p: Profile) -> Bool { startup.contains(p.id) }
    /// The shortcut that opens this profile from anywhere ("⌃⌥2", "⌃⌥W").
    func globalShortcut(of p: Profile) -> String? {
        shortcuts.effective(for: p, profiles: profiles)?.combo.display
    }
    func type(of p: Profile) -> ProfileType? { TypeStore.find(p.typeID, in: types) }
    func usage(of p: Profile) -> ResourceUsage? { resources[p.id] }
    /// Active seconds today (Claude Code and window time, merged).
    func todaySeconds(of p: Profile) -> Double { insights.days[ActivityLog.key(Date())]?[p.id]?.active ?? 0 }
    var todayTotal: Double { (insights.days[ActivityLog.key(Date())] ?? [:]).values.reduce(0) { $0 + $1.active } }

    func start() {
        guard !started else { return }
        started = true
        reload()
        // Slow safety poll; launches and quits are picked up instantly below.
        timer = Timer.scheduledTimer(withTimeInterval: 4, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.poll() }
        }
        timer?.tolerance = 1
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Paths.claudeBundleID else { return }
                let launched = name == NSWorkspace.didLaunchApplicationNotification
                Task { @MainActor in
                    self?.pollSoon()
                    if launched { self?.afterLaunch() }
                }
            })
        }
        startActivityClock()
        refreshInsights()
        insightsTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshInsights() }
        }
        insightsTimer?.tolerance = 10
        work.async { Launchers.sync(ProfileService.loadProfiles()) }
        if LinkRouter.enabled { LinkRouter.claim() }
        GlobalHotKey.shared.perform = { [weak self] action in
            Task { @MainActor in self?.run(action) }
        }
        applyShortcuts()
        refreshStorage()
        observers.append(center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in
                self?.refreshLimits(olderThan: 60)
                self?.catchUpSchedules()
            }
        })
        if limitsEnabled { startLimits() }
        startAgents()
        startSchedules()
        Notifier.shared.onOpenIdentity = { [weak self] in self?.showWindow(.identity) }
    }

    // MARK: Refresh

    func reload() {
        work.async { [weak self] in
            let profiles = ProfileService.loadProfiles()
            let unmanaged = ProfileService.unmanagedFolders()
            let types = TypeStore.all()
            let version = Paths.claudeApp.flatMap(bundleVersion)
            let accounts = Account.all(profiles)
            let estimate = VMSharing.estimate(Self.sharingOrder(profiles).map(\.dataDir))
            Task { @MainActor in
                guard let self else { return }
                if profiles != self.profiles { self.profiles = profiles }
                if accounts != self.accounts { self.accounts = accounts }
                if estimate != self.vmEstimate { self.vmEstimate = estimate }
                if unmanaged != self.unmanaged { self.unmanaged = unmanaged }
                if types != self.types { self.types = types }
                if version != self.claudeVersion { self.claudeVersion = version }
                self.poll()
            }
        }
    }

    /// A Claude just started or quit. Its arguments show up in ps a moment
    /// after launch, so look twice.
    private func pollSoon() {
        for delay in [0.3, 1.5] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.poll() }
        }
    }

    /// Who is running, which clones are behind, and (with the watchdog on) put
    /// back any clone an update relaunched without its profile.
    func poll() {
        guard !scanning else { rescanQueued = true; return }
        scanning = true
        pollCount += 1
        let profiles = self.profiles
        let checkDisk = pollCount % 6 == 0
        work.async { [weak self] in
            let snap = ProcessScanner.snapshot(for: profiles)
            let outdated = Set(CloneManager.outdated(profiles))
            let signIn = SignIn.states(profiles)
            let usage = Resources.sample(snap.pids).mapValues { u in
                // Rounded so tiny changes don't redraw every view each poll.
                ResourceUsage(memory: (u.memory >> 24) << 24, cpu: u.cpu.rounded(), processes: u.processes)
            }
            let fresh = checkDisk ? ProfileService.loadProfiles() : nil
            let unmanaged = checkDisk ? ProfileService.unmanagedFolders() : nil
            let types = checkDisk ? TypeStore.all() : nil
            let accounts = checkDisk ? Account.all(profiles) : nil
            Task { @MainActor in
                guard let self else { return }
                self.scanning = false
                if let types, types != self.types { self.types = types }
                if let accounts, accounts != self.accounts { self.accounts = accounts }
                if snap.pids != self.running { self.running = snap.pids }
                if snap.inMainApp != self.inMainApp { self.inMainApp = snap.inMainApp }
                if outdated != self.outdated { self.outdated = outdated }
                if signIn != self.signIn {
                    // Just signed in (or out): limits follow the account.
                    let changed = signIn.contains { self.signIn[$0.key] != $0.value }
                    self.signIn = signIn
                    if changed { self.refreshLimits(olderThan: 20) }
                }
                if usage != self.resources { self.resources = usage }
                if let fresh, fresh != self.profiles { self.profiles = fresh }
                if let unmanaged, unmanaged != self.unmanaged { self.unmanaged = unmanaged }
                if SettingKey.bool(SettingKey.watchdog, default: true) {
                    for stray in snap.strays where !self.rehoming.contains(stray.slug) {
                        self.rehome(stray)
                    }
                }
                if checkDisk, LinkRouter.enabled { LinkRouter.claim() }
                if self.rescanQueued { self.rescanQueued = false; self.poll() }
            }
        }
    }

    private func rehome(_ stray: Stray) {
        rehoming.insert(stray.slug)
        work.async { [weak self] in
            try? ProfileService.rehome(stray)
            Task { @MainActor in
                self?.rehoming.remove(stray.slug)
                self?.afterLaunch()
            }
        }
    }

    // MARK: Actions

    /// Runs `job` off the main thread with the card showing a spinner, then
    /// reloads. Errors land in the alert.
    private func perform(_ id: String?, _ job: @escaping () throws -> Void, then: (() -> Void)? = nil) {
        if let id { busy.insert(id) }
        work.async { [weak self] in
            var failure: String?
            do { try job() } catch { failure = error.localizedDescription }
            Task { @MainActor in
                guard let self else { return }
                if let id { self.busy.remove(id) }
                if let failure { self.errorMessage = failure }
                then?()
                self.reload()
            }
        }
    }

    func launch(_ p: Profile) {
        guard !busy.contains(p.id) else { return }
        perform(p.id, { try ProfileService.launch(p) }, then: { [weak self] in self?.afterLaunch() })
    }

    /// Claude registers itself for claude:// as it starts; take the scheme back
    /// before its sign-in link comes back from the browser.
    private func afterLaunch() {
        guard LinkRouter.enabled else { return }
        for delay in [2.0, 6.0, 15.0] {
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { LinkRouter.claim() }
        }
    }

    func quit(_ p: Profile) {
        perform(nil) { ProfileService.quit(p) }
    }

    /// Quits every running profile except this one.
    func quitOthers(_ keep: Profile) {
        for p in profiles where p.id != keep.id && isRunning(p) { quit(p) }
    }

    // MARK: Activity

    private func startActivityClock() {
        lastTick = Date()
        activityTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tickActivity() }
        }
        activityTimer?.tolerance = 1
        let center = DistributedNotificationCenter.default()
        observers.append(center.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.screenLocked = true }
        })
        observers.append(center.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.screenLocked = false; self?.lastTick = Date() }
        })
    }

    private func tickActivity() {
        let now = Date()
        let elapsed = now.timeIntervalSince(lastTick)
        lastTick = now
        let credit = ActivityClock.credit(elapsed: elapsed, idle: ActivityClock.idleSeconds, locked: screenLocked)
        if credit > 0, let id = ActivityClock.frontProfile(running: running) {
            activityLog.add(credit, to: id, on: now)
        }
        if now.timeIntervalSince(lastActivityPublish) >= 30 { publishActivity() }
        if now.timeIntervalSince(lastActivitySave) >= 60 { saveActivity() }
    }

    func publishActivity() {
        lastActivityPublish = Date()
        if activityLog != activity {
            activity = activityLog
            refreshInsights()
        }
    }

    func saveActivity() {
        lastActivitySave = Date()
        activityLog.prune()
        ActivityFile.save(activityLog)
    }

    /// Reads new Claude Code history (only what changed) and rebuilds the
    /// numbers with the latest window time.
    func refreshInsights() {
        guard !insightsRunning else { return }
        insightsRunning = true
        let firstRun = insights.builtAt == .distantPast
        let window = activityLog
        insightsQueue.async { [weak self] in
            let profiles = ProfileService.loadProfiles()
            var lastSent = 0.0
            let transcripts = CodeHistory.refresh(profiles) { value in
                guard firstRun, value - lastSent >= 0.02 || value >= 1 else { return }
                lastSent = value
                Task { @MainActor in self?.insightsProgress = value < 1 ? value : nil }
            }
            let sessions = profiles.flatMap(CodeHistory.sessions(for:))
            let built = InsightsBuilder.build(profiles: profiles, sessions: sessions, transcripts: transcripts, window: window)
            Task { @MainActor in
                guard let self else { return }
                self.insightsRunning = false
                self.insightsProgress = nil
                if built != self.insights { self.insights = built }
                self.scanIdentitiesIfDue()
            }
        }
    }

    func resetActivity() {
        activityLog = ActivityLog()
        saveActivity()
        publishActivity()
    }

    /// Quits every running profile after asking once.
    func quitAll() {
        let running = profiles.filter(isRunning)
        guard !running.isEmpty else { return }
        let alert = NSAlert()
        alert.messageText = "Quit \(running.count == 1 ? running[0].displayName : "all \(running.count) profiles")?"
        alert.informativeText = running.map(\.displayName).joined(separator: ", ")
            + " will quit. Chats are saved; anything running in Claude Code stops."
        alert.addButton(withTitle: "Quit")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        for p in running { quit(p) }
    }

    /// Claude's own actions (the ones in its Dock menu), sent to one profile.
    enum ClaudeAction: CaseIterable {
        case newChat, newCodeSession, continueLastSession, waitingSessions

        var title: String {
            switch self {
            case .newChat: return "New Chat"
            case .newCodeSession: return "New Code Session"
            case .continueLastSession: return "Continue Last Code Session"
            case .waitingSessions: return "Sessions Waiting for You"
            }
        }

        var symbol: String {
            switch self {
            case .newChat: return "bubble.left.and.text.bubble.right"
            case .newCodeSession: return "chevron.left.forwardslash.chevron.right"
            case .continueLastSession: return "arrow.uturn.forward"
            case .waitingSessions: return "bell.badge"
            }
        }

        var url: URL {
            switch self {
            case .newChat: return URL(string: "claude://claude.ai/new?surface=chat&source=desktop_action")!
            case .newCodeSession: return URL(string: "claude://code/new?source=desktop_action")!
            case .continueLastSession: return URL(string: "claude://code/continue?session=last&source=desktop_action")!
            case .waitingSessions: return URL(string: "claude://code/needs-input?source=desktop_action")!
            }
        }
    }

    func perform(_ action: ClaudeAction, in p: Profile) {
        open(action.url, in: p)
    }

    func requestEdit(_ p: Profile) {
        editRequest = p
    }

    func requestDetails(_ p: Profile) {
        detailsRequest = p
    }

    // MARK: Startup

    func setOpensAtLogin(_ p: Profile, _ on: Bool) {
        Startup.set(p.id, on)
        startup = Startup.ids
    }

    /// Opens every startup profile that isn't running yet, one after another.
    /// Reads the disk itself, so it works right at app launch, before the
    /// first refresh has published anything.
    func launchStartupProfiles() {
        let ids = Startup.ids
        guard !ids.isEmpty else { return }
        perform(nil, {
            let fresh = ProfileService.loadProfiles()
            let running = ProcessScanner.snapshot(for: fresh).pids
            for p in fresh where ids.contains(p.id) && running[p.id] == nil {
                try ProfileService.launch(p)
                usleep(400_000)
            }
        }, then: { [weak self] in self?.afterLaunch() })
    }

    // MARK: Storage

    func refreshStorage() {
        work.async { [weak self] in
            // Fresh from disk: at app start the published list isn't loaded yet.
            let profiles = ProfileService.loadProfiles()
            var reports: [String: StorageReport] = [:]
            for p in profiles { reports[p.id] = Storage.report(for: p.dataDir) }
            let estimate = VMSharing.estimate(Self.sharingOrder(profiles).map(\.dataDir))
            Task { @MainActor in
                self?.storage = reports
                if estimate != self?.vmEstimate { self?.vmEstimate = estimate }
            }
        }
    }

    func clearCaches(_ p: Profile) {
        guard !isRunning(p) else {
            errorMessage = "Quit \(p.displayName) first: Claude is using its caches."
            return
        }
        perform(p.id) { [weak self] in
            let freed = Storage.clearCaches(in: p.dataDir)
            Task { @MainActor in
                self?.notice = "Cleared \(freed.byteString) of caches from \(p.displayName)."
                self?.refreshStorage()
            }
        }
    }

    /// The default install first (it's usually the original download), then
    /// the oldest profiles: their copy becomes the shared one.
    nonisolated static func sharingOrder(_ profiles: [Profile]) -> [Profile] {
        profiles.sorted { a, b in
            if a.isDefault != b.isDefault { return a.isDefault }
            return (a.createdAt ?? .distantPast) < (b.createdAt ?? .distantPast)
        }
    }

    /// Shares identical VM files between profiles. Profiles that are open are
    /// quit first (politely; nothing is forced) and reopened afterwards.
    func reclaimSpace() {
        guard reclaimProgress == nil else { return }
        let all = profiles
        let open = all.filter(isRunning)
        let alert = NSAlert()
        alert.messageText = "Free up to \(vmEstimate.reclaimable.byteString)?"
        alert.informativeText = """
            Each profile downloaded its own copy of Claude's virtual machine. Files that are \
            byte-for-byte identical will share disk space instead (APFS clones): every profile \
            keeps its own copy, and a later change to one doesn't touch the others.
            """ + (open.isEmpty ? "" : "\n\n\(open.map(\.displayName).joined(separator: ", ")) will quit and reopen when it's done.")
        alert.addButton(withTitle: open.isEmpty ? "Free Up Space" : "Quit and Free Up Space")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        reclaimProgress = 0
        work.async { [weak self] in
            var stillOpen: [String] = []
            for p in open where !ProfileService.quitAndWait(p) { stillOpen.append(p.displayName) }
            var freed: Int64 = 0
            var failure: String?
            if stillOpen.isEmpty {
                do {
                    freed = try VMSharing.share(Self.sharingOrder(all).map(\.dataDir)) { value in
                        Task { @MainActor in self?.reclaimProgress = value }
                    }
                } catch {
                    failure = error.localizedDescription
                }
            } else {
                failure = "\(stillOpen.joined(separator: ", ")) didn't quit, so nothing was changed. Close any open dialogs there and try again."
            }
            for p in open { _ = try? ProfileService.launch(p); usleep(400_000) }
            Task { @MainActor in
                guard let self else { return }
                self.reclaimProgress = nil
                if let failure { self.errorMessage = failure }
                else { self.notice = freed > 0 ? "Freed \(freed.byteString). Your profiles now share Claude's VM files." : "Nothing to free: the VM files already share space." }
                self.refreshStorage()
                self.reload()
            }
        }
    }

    /// Creates a profile, optionally starting from another profile's settings
    /// and opening it right away so you can sign in.
    func create(name: String, color: ProfileColor, note: String, typeID: String?,
                copyFrom source: Profile? = nil, open: Bool = false, claudeCode: ClaudeCodeHome = .shared) {
        perform(nil, {
            let p = try ProfileService.create(name: name, color: color, note: note, typeID: typeID, claudeCode: claudeCode)
            if let source {
                try SettingsCopy.copy(SettingsCopy.items(from: source, toData: p.dataDir, toCode: p.claudeConfigDir))
            }
            Launchers.sync(ProfileService.loadProfiles())
            if open { try ProfileService.launch(p) }
        }, then: { [weak self] in if open { self?.afterLaunch() } })
    }

    // MARK: Order

    /// Saves a new arrangement (from dragging) and applies it everywhere.
    func setOrder(_ ids: [String]) {
        ProfileOrder.save(ids)
        let ordered = ProfileOrder.apply(profiles, order: ids)
        if ordered != profiles { profiles = ordered }
    }

    func resetOrder() {
        ProfileOrder.reset()
        reload()
    }

    // MARK: Sessions

    /// Continues a Claude Code session in the profile it ran in.
    func openSession(_ s: SessionStat) {
        guard let url = s.continueURL, let p = profiles.first(where: { $0.id == s.profileID }) else {
            errorMessage = "This session can't be reopened from here."
            return
        }
        open(url, in: p)
    }

    /// Takes effect the next time the profile opens.
    func setClaudeCode(_ p: Profile, _ home: ClaudeCodeHome) {
        perform(p.id) { try ProfileService.setClaudeCode(p, home) }
    }

    /// Reopens a profile that runs inside the main Claude.app in its own app,
    /// so the Dock's Claude is Default again. Claude may ask before quitting.
    func moveToOwnApp(_ p: Profile) {
        perform(p.id, {
            guard ProfileService.quitAndWait(p, timeout: 30) else {
                throw AppError("\(p.displayName) didn't quit, so it wasn't moved. Check its window, then try again.")
            }
            usleep(800_000)
            try ProfileService.launch(p)
        }, then: { [weak self] in self?.afterLaunch() })
    }

    func update(_ p: Profile, name: String, color: ProfileColor, note: String, typeID: String?) {
        perform(p.id) {
            try ProfileService.update(p, displayName: name, color: color, note: note, typeID: typeID)
            Launchers.sync(ProfileService.loadProfiles())
        }
    }

    func setColor(_ p: Profile, _ color: ProfileColor) {
        update(p, name: p.displayName, color: color, note: p.note, typeID: p.typeID)
    }

    func setType(_ p: Profile, _ type: ProfileType?) {
        update(p, name: p.displayName, color: type?.profileColor ?? p.color, note: p.note, typeID: type?.id)
    }

    func remove(_ p: Profile, deleteData: Bool) {
        perform(p.id) { try ProfileService.remove(p, deleteData: deleteData) }
    }

    func adopt(_ slug: String) {
        perform(nil) {
            try ProfileService.adopt(slug: slug)
            Launchers.sync(ProfileService.loadProfiles())
        }
    }

    // MARK: Types

    func saveType(_ type: ProfileType) {
        perform(nil) { try TypeStore.upsert(type) }
    }

    func deleteType(_ type: ProfileType) {
        perform(nil) { try TypeStore.delete(type.id) }
    }

    func count(of type: ProfileType) -> Int {
        profiles.filter { self.type(of: $0)?.id == type.id }.count
    }

    // MARK: Settings

    func rebuildLaunchers() {
        perform(nil) {
            Launchers.removeAll()
            Launchers.sync(ProfileService.loadProfiles())
        }
    }

    func setLaunchers(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: Launchers.enabledKey)
        perform(nil) { Launchers.sync(ProfileService.loadProfiles()) }
    }

    func setRouting(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: LinkRouter.enabledKey)
        if on { LinkRouter.claim() } else { LinkRouter.release() }
    }

    // MARK: Shortcuts

    var selectedProfile: Profile? { profiles.first { $0.id == selectedID } }

    /// Registers every global shortcut and notes the ones another app holds.
    func applyShortcuts() {
        GlobalHotKey.shared.apply(shortcuts.bindings(profiles: profiles))
        let failed = GlobalHotKey.shared.failed
        if failed != shortcutFailures { shortcutFailures = failed }
    }

    /// Assigns a shortcut; returns the action that had it before, if any.
    @discardableResult
    func setShortcut(_ combo: KeyCombo?, for action: ShortcutAction) -> ShortcutAction? {
        let taken = shortcuts.set(combo, for: action, profiles: profiles)
        applyShortcuts()
        objectWillChange.send()
        return taken
    }

    func resetShortcut(_ action: ShortcutAction) {
        shortcuts.reset(action)
        applyShortcuts()
        objectWillChange.send()
    }

    func resetAllShortcuts() {
        shortcuts.resetAll()
        applyShortcuts()
        objectWillChange.send()
    }

    func setProfileShortcuts(_ on: Bool) {
        shortcuts.positional = on
        applyShortcuts()
        objectWillChange.send()
    }

    /// The profile you're working in: the one in front, else the one used last.
    var currentProfile: Profile? {
        if let pid = NSWorkspace.shared.frontmostApplication?.processIdentifier,
           let id = running.first(where: { $0.value == pid })?.key,
           let p = profiles.first(where: { $0.id == id }) { return p }
        let last = UserDefaults.standard.string(forKey: ProfileService.lastLaunchedKey)
        return profiles.first { $0.id == last }
            ?? profiles.filter(isRunning).max { ($0.lastUsed ?? .distantPast) < ($1.lastUsed ?? .distantPast) }
            ?? profiles.first
    }

    func run(_ action: ShortcutAction) {
        switch action {
        case .quickSwitch:
            QuickSwitcher.shared.toggle()
        case .ask:
            AskBar.shared.toggle()
        case .prompts:
            AskBar.shared.togglePrompts()
        case .inbox:
            showWindow(.inbox)
        case .nextProfile:
            cycleRunning()
        case .newChat:
            if let p = currentProfile { perform(.newChat, in: p) }
        case .newCodeSession:
            if let p = currentProfile { perform(.newCodeSession, in: p) }
        case .continueSession:
            if let s = insights.sessions.filter({ $0.continueURL != nil }).max(by: { $0.end < $1.end }) {
                openSession(s)
            } else {
                notice = "No Claude Code session to continue yet."
            }
        case .showMenu:
            if UserDefaults.standard.object(forKey: SettingKey.showMenuBar) as? Bool ?? true {
                MenuBarPanel.open()
            } else {
                showWindow()
            }
        case .showActivity:
            showWindow(.activity)
        case .profile(let id):
            if let p = profiles.first(where: { $0.id == id }) { launch(p) }
        }
    }

    /// Brings the next running profile forward (after the one in front), in
    /// your order, wrapping around.
    func cycleRunning() {
        let open = profiles.filter(isRunning)
        guard !open.isEmpty else {
            notice = "No profile is running."
            return
        }
        let front = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let index = open.firstIndex { running[$0.id] == front }
        let next = index.map { open[($0 + 1) % open.count] } ?? open[0]
        launch(next)
    }

    /// Brings up the main window, optionally on a sidebar section.
    func showWindow(_ section: SidebarItem? = nil) {
        NSApp.activate(ignoringOtherApps: true)
        if let window = NSApp.windows.first(where: { $0.identifier?.rawValue.hasPrefix("main") == true }) {
            window.makeKeyAndOrderFront(nil)
        } else {
            openMainWindow?()
        }
        if let section { sidebarRequest = section }
    }

    // MARK: Plan limits

    func setLimitsEnabled(_ on: Bool) {
        UserDefaults.standard.set(on, forKey: SettingKey.planLimits)
        limitsEnabled = on
        if on {
            limitsDenied = false
            startLimits()
        } else {
            limitsTimer?.invalidate()
            limitsTimer = nil
            limitProblems = [:]
        }
    }

    private func startLimits() {
        limitsTimer?.invalidate()
        // Claude refreshes its own meter about this often; claude.ai doesn't
        // need to hear from us more.
        limitsTimer = Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refreshLimits() }
        }
        limitsTimer?.tolerance = 30
        refreshLimits()
    }

    /// Asks claude.ai for every signed-in profile's limits, one after another.
    /// `retry` asks the keychain again after the user declined; `olderThan`
    /// skips the call when the last one is that recent.
    func refreshLimits(retry: Bool = false, olderThan age: TimeInterval = 0) {
        guard limitsEnabled, !limitsRefreshing else { return }
        if retry { limitsDenied = false }
        guard !limitsDenied else { return }
        guard age <= 0 || Date().timeIntervalSince(lastLimitsRefresh) >= age else { return }
        lastLimitsRefresh = Date()
        let fm = FileManager.default
        let targets = profiles.filter {
            signIn[$0.id] != .signedOut && fm.fileExists(atPath: $0.dataDir.appendingPathComponent("Cookies").path)
        }
        let skipped = profiles.filter { p in !targets.contains { $0.id == p.id } }.map(\.id)
        limitsRefreshing = true
        // Runs on the main actor between awaits; the fetch itself (keychain,
        // cookies, network) is nonisolated and runs off it.
        Task { [weak self] in
            var results: [String: Result<PlanLimits, LimitsProblem>] = [:]
            for p in targets {
                do {
                    results[p.id] = .success(try await PlanLimitsClient.fetch(p))
                } catch let problem as LimitsProblem {
                    results[p.id] = .failure(problem)
                    // One answer for all: the key is shared by every profile.
                    if problem == .accessDenied {
                        for t in targets { results[t.id] = .failure(.accessDenied) }
                        break
                    }
                } catch {
                    results[p.id] = .failure(.failed(error.localizedDescription))
                }
            }
            self?.applyLimits(results, skipped: skipped)
        }
    }

    private func applyLimits(_ results: [String: Result<PlanLimits, LimitsProblem>], skipped: [String]) {
        limitsRefreshing = false
        guard limitsEnabled else { return }
        var next = limits
        var problems = limitProblems
        for (id, result) in results {
            switch result {
            case .success(let value):
                next[id] = value
                problems[id] = nil
            case .failure(let problem):
                problems[id] = problem
                if problem == .signedOut { next[id] = nil }
                if problem == .accessDenied { limitsDenied = true }
            }
        }
        for id in skipped {
            next[id] = nil
            problems[id] = nil
        }
        let ids = Set(profiles.map(\.id))
        next = next.filter { ids.contains($0.key) }
        problems = problems.filter { ids.contains($0.key) }
        if next != limits {
            limits = next
            LimitsFile.save(next)
        }
        if problems != limitProblems { limitProblems = problems }
    }

    /// When the newest limits were read, for "Updated 2 min ago".
    var limitsUpdated: Date? { limits.values.map(\.fetchedAt).max() }

    // MARK: Saved prompts

    func savePrompt(_ prompt: SavedPrompt) {
        var next = prompts
        if let i = next.firstIndex(where: { $0.id == prompt.id }) { next[i] = prompt } else { next.append(prompt) }
        commitPrompts(next)
    }

    /// Saves `text` as it is, named after its first words. Returns the prompt
    /// and whether it's new: the same text is never saved twice.
    func quickSavePrompt(_ text: String, mode: AskMode?) -> (prompt: SavedPrompt, isNew: Bool)? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if let same = prompts.first(where: { $0.text == text }) { return (same, false) }
        let p = SavedPrompt(title: PromptLibrary.title(for: text), text: text, mode: mode?.rawValue)
        savePrompt(p)
        return (p, true)
    }

    func deletePrompt(_ prompt: SavedPrompt) {
        commitPrompts(prompts.filter { $0.id != prompt.id })
    }

    func togglePin(_ prompt: SavedPrompt) {
        guard var p = prompts.first(where: { $0.id == prompt.id }) else { return }
        p.pinned.toggle()
        savePrompt(p)
    }

    func markPromptUsed(_ prompt: SavedPrompt) {
        guard var p = prompts.first(where: { $0.id == prompt.id }) else { return }
        p.lastUsed = Date()
        p.useCount += 1
        savePrompt(p)
    }

    /// Copies the text as saved, blanks and all.
    func copyPrompt(_ prompt: SavedPrompt) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(prompt.text, forType: .string)
        markPromptUsed(prompt)
    }

    /// Opens the editor in the main window on `draft`.
    func editPrompt(_ draft: SavedPrompt) {
        showWindow(.prompts)
        promptDraft = draft
    }

    private func commitPrompts(_ next: [SavedPrompt]) {
        prompts = next
        promptQueue.async { [weak self] in
            do {
                try PromptLibrary.save(next)
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in self?.errorMessage = "Couldn't save your prompts: \(message)" }
            }
        }
    }

    // MARK: Git identity

    /// Projects that would commit as the wrong person.
    var wrongIdentities: [RepoCheck] { gitReport?.repos.filter { $0.state == .wrong } ?? [] }

    /// Where Claude Code has worked, in any account.
    private var projectFolders: Set<String> {
        Set(insights.sessions.compactMap(\.cwd) + agents.compactMap(\.folder))
            .filter { !$0.hasPrefix("/private/tmp/") && !$0.hasPrefix("/private/var/") && !$0.hasPrefix("/tmp/") }
    }

    func enableIdentities() {
        var c = gitConfig
        c.enabled = true
        commitIdentities(c)
        Notifier.shared.requestPermission { _ in }
    }

    func saveIdentity(_ identity: GitIdentity) {
        var c = gitConfig
        c.enabled = true
        if let i = c.identities.firstIndex(where: { $0.id == identity.id }) { c.identities[i] = identity } else { c.identities.append(identity) }
        commitIdentities(c)
    }

    func deleteIdentity(_ identity: GitIdentity) {
        var c = gitConfig
        c.identities.removeAll { $0.id == identity.id }
        commitIdentities(c)
    }

    func setStopCommits(_ on: Bool) {
        var c = gitConfig
        c.stopCommits = on
        commitIdentities(c)
    }

    func setStopSecrets(_ on: Bool) {
        var c = gitConfig
        c.stopSecrets = on
        commitIdentities(c)
    }

    /// Checks `file` for secrets again.
    func disallowSecrets(in file: String, of repo: RepoCheck) {
        gitQueue.async { [weak self] in
            var message: String?
            do { try SecretGuard.disallow(file, in: repo.path) } catch { message = error.localizedDescription }
            Task { @MainActor in
                if let message { self?.errorMessage = message }
                self?.scanIdentities()
            }
        }
    }

    func ignoreIdentity(of repo: RepoCheck, _ on: Bool) {
        var c = gitConfig
        if on { c.ignore(repo.path) } else { c.ignored.removeAll { $0 == repo.path } }
        commitIdentities(c)
    }

    /// "This project commits as …": remembers it and makes it so.
    func setIdentity(_ identity: GitIdentity, for repo: RepoCheck) {
        var c = gitConfig
        c.assign(repo.path, to: identity)
        commitIdentities(c, scan: false)
        fixIdentities([(repo.path, identity)])
    }

    func fixIdentities(_ repos: [RepoCheck]) {
        fixIdentities(repos.compactMap { r in r.identity.map { (r.path, $0) } })
    }

    private func fixIdentities(_ jobs: [(String, GitIdentity)]) {
        gitQueue.async { [weak self] in
            var problems: [String] = []
            for (path, identity) in jobs {
                do { try GitGuard.fix(path, as: identity) } catch { problems.append(error.localizedDescription) }
            }
            let message = problems.joined(separator: "\n\n")
            Task { @MainActor in
                if !message.isEmpty { self?.errorMessage = message }
                self?.scanIdentities()
            }
        }
    }

    private func commitIdentities(_ next: GitIdentityConfig, scan: Bool = true) {
        gitConfig = next
        saveIdentities()
        if scan { scanIdentities() }
    }

    private func saveIdentities() {
        let config = gitConfig
        gitQueue.async { [weak self] in
            do { try config.save() } catch {
                let message = error.localizedDescription
                Task { @MainActor in self?.errorMessage = "Couldn't save your Git identities: \(message)" }
            }
        }
    }

    /// In the background: when Claude Code starts in a new folder, and every
    /// ten minutes for changes made to Git's config elsewhere.
    private func scanIdentitiesIfDue() {
        guard gitConfig.enabled, projectFolders != gitFolders || Date().timeIntervalSince(lastGitScan) > 600 else { return }
        scanIdentities(quiet: false)
    }

    /// `quiet`: you're looking at the result, so nothing is announced.
    func scanIdentities(quiet: Bool = true) {
        guard gitConfig.enabled else { return }
        gitQuiet = gitScanning ? gitQuiet || quiet : quiet
        guard !gitScanning else { gitScanAgain = true; return }
        gitScanning = true
        lastGitScan = Date()
        gitFolders = projectFolders
        let config = gitConfig, folders = gitFolders.sorted()
        gitQueue.async { [weak self] in
            let report = GitGuard.scan(config, folders: folders)
            // A project on a disk that isn't there now still has its hook.
            let away = config.hooked.filter { !FileManager.default.fileExists(atPath: $0) }
            Task { @MainActor in
                guard let self else { return }
                self.gitScanning = false
                if self.gitScanAgain {
                    self.gitScanAgain = false
                    return self.scanIdentities(quiet: self.gitQuiet)
                }
                if report != self.gitReport { self.gitReport = report }
                let hooked = report.hooked + away
                if hooked != self.gitConfig.hooked {
                    self.gitConfig.hooked = hooked
                    self.saveIdentities()
                }
                self.announceIdentities()
            }
        }
    }

    private func announceIdentities() {
        let wrong = wrongIdentities
        let known = Set(UserDefaults.standard.stringArray(forKey: SettingKey.identityAlerted) ?? [])
        let keys = wrong.map(\.alertKey)
        if Set(keys) != known { UserDefaults.standard.set(keys, forKey: SettingKey.identityAlerted) }
        guard !gitQuiet else { return }
        for r in wrong where !known.contains(r.alertKey) {
            guard let identity = r.identity else { continue }
            Notifier.shared.post(id: "identity-\(r.path)", title: "Wrong Git email in \(r.name)", subtitle: nil,
                                 body: "It would commit as \(r.email ?? "no one"), not \(identity.email).",
                                 profileID: "", sessionID: "", extra: ["identity": r.path])
        }
    }

    // MARK: Scheduled prompts

    private func startSchedules() {
        Notifier.shared.onOpenRun = { [weak self] id in
            self?.showWindow(.schedules)
            self?.runRequest = id
        }
        DistributedNotificationCenter.default().addObserver(forName: ScheduleRunner.finishedNote, object: nil, queue: .main) { [weak self] note in
            let id = note.object as? String
            Task { @MainActor in
                self?.reloadSchedules()
                self?.reloadRuns()
                if let id { self?.announce(runID: id) }
            }
        }
        reloadRuns()
        scheduleQueue.async { [weak self] in
            ClaudeCLI.captureLoginPath()
            let tasks = Schedules.load()
            try? ScheduleAgent.sync(tasks)
            Task { @MainActor in self?.catchUpSchedules() }
        }
    }

    /// Anything missed while this Mac was off or asleep (launchd covers sleep;
    /// this covers a restart).
    func catchUpSchedules() {
        scheduleQueue.async { ScheduleRunner.runDue() }
    }

    /// The runner changes schedules too (a one-time schedule turns itself
    /// off once it runs), so the list follows the file.
    func reloadSchedules() {
        let stamp = (try? Schedules.file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        guard stamp != schedulesStamp else { return }
        schedulesStamp = stamp
        let fresh = Schedules.load()
        if fresh != schedules { schedules = fresh }
    }

    private func reloadRunsIfChanged() {
        reloadSchedules()
        let stamp = (try? Schedules.runsDir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if stamp != runsStamp || scheduleRuns.contains(where: \.isRunning) { reloadRuns() }
    }

    func reloadRuns() {
        runsStamp = (try? Schedules.runsDir.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        scheduleQueue.async { [weak self] in
            var runs = Schedules.runs()
            // A run whose process is gone without a result was cut off.
            for i in runs.indices where runs[i].isRunning {
                let alive = runs[i].pid.map { kill($0, 0) == 0 } ?? (Date().timeIntervalSince(runs[i].started) < 30)
                if !alive {
                    runs[i].status = .failed
                    runs[i].finished = Date()
                    runs[i].error = "It stopped without finishing (the Mac may have slept or shut down)."
                    Schedules.save(runs[i])
                }
            }
            let latest = runs
            Task { @MainActor in
                guard let self else { return }
                if latest != self.scheduleRuns { self.scheduleRuns = latest }
            }
        }
    }

    /// A new schedule filled in from what you're doing: the account you're
    /// in, your latest project folder, or one of the starter ideas.
    func newScheduleDraft(idea: ScheduleIdeas.Idea? = nil, prompt: String = "", profileID: String? = nil,
                          folder: String? = nil) -> ScheduledPrompt {
        let pid = profileID ?? currentProfile?.id ?? profiles.first?.id ?? Profile.defaultID
        return ScheduledPrompt(name: idea?.name ?? "", prompt: idea?.prompt ?? prompt, profileID: pid,
                               folder: folder ?? AskModel.recentFolders(self).first ?? "",
                               schedule: idea?.schedule ?? .weekdays(hour: 9, minute: 0),
                               permission: idea?.permission ?? .auto)
    }

    func runs(of task: ScheduledPrompt) -> [ScheduleRun] { scheduleRuns.filter { $0.taskID == task.id } }
    var runningCount: Int { scheduleRuns.filter(\.isRunning).count }

    func saveSchedule(_ task: ScheduledPrompt) {
        var next = schedules
        if let i = next.firstIndex(where: { $0.id == task.id }) { next[i] = task } else { next.append(task) }
        commitSchedules(next)
        if task.notify { Notifier.shared.requestPermission { _ in } }
    }

    func deleteSchedule(_ task: ScheduledPrompt) {
        commitSchedules(schedules.filter { $0.id != task.id })
        scheduleQueue.async { [weak self] in
            Schedules.deleteRuns(of: task.id)
            Task { @MainActor in self?.reloadRuns() }
        }
    }

    func setEnabled(_ task: ScheduledPrompt, _ on: Bool) {
        var t = task
        t.enabled = on
        // Turning a schedule back on starts it from now, not from its past.
        if on { t.createdAt = Date() }
        saveSchedule(t)
    }

    private func commitSchedules(_ next: [ScheduledPrompt]) {
        schedules = next
        scheduleQueue.async { [weak self] in
            do {
                try Schedules.save(next)
                let stamp = (try? Schedules.file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                Task { @MainActor in self?.schedulesStamp = stamp }
                try ScheduleAgent.sync(next)
            } catch {
                let message = error.localizedDescription
                Task { @MainActor in self?.errorMessage = "Couldn't save the schedule: \(message)" }
            }
        }
    }

    func runNow(_ task: ScheduledPrompt) {
        scheduleQueue.async { [weak self] in
            ScheduleRunner.spawn(task.id, fire: nil)
            Thread.sleep(forTimeInterval: 0.6)
            Task { @MainActor in self?.reloadRuns() }
        }
    }

    func stopRun(_ run: ScheduleRun) {
        scheduleQueue.async { [weak self] in
            ScheduleRunner.stop(run)
            Task { @MainActor in self?.reloadRuns() }
        }
    }

    /// Checks which profiles Claude Code is signed in for.
    func refreshCLIAuth() {
        let profiles = self.profiles
        scheduleQueue.async { [weak self] in
            let bin = ClaudeCLI.binary(profiles)
            var out: [String: ClaudeCLI.Auth] = [:]
            for p in profiles { if let a = ClaudeCLI.auth(p, binary: bin) { out[p.id] = a } }
            let result = out
            Task { @MainActor in
                self?.cliAuth = result
                self?.cliChecked = true
            }
        }
    }

    func signInForSchedules(_ p: Profile) {
        do {
            try ClaudeCLI.signIn(p, email: account(of: p)?.email)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func resumeInTerminal(_ run: ScheduleRun) {
        guard let p = profiles.first(where: { $0.id == run.profileID }) else { return }
        do { try ClaudeCLI.resumeInTerminal(run, profile: p) } catch { errorMessage = error.localizedDescription }
    }

    /// Opens a run's conversation in the profile's Claude Desktop, which
    /// imports Claude Code sessions through claude://claude.ai/resume.
    func openRunInClaude(_ run: ScheduleRun) {
        guard let session = run.sessionID, let p = profiles.first(where: { $0.id == run.profileID }),
              let url = URL(string: "claude://claude.ai/resume?session=\(session)") else { return }
        scheduleQueue.async { [weak self] in
            ClaudeCLI.prepareForDesktop(run, profile: p)
            Task { @MainActor in self?.open(url, in: p) }
        }
    }

    private func announce(runID: String) {
        guard let run = scheduleRuns.first(where: { $0.id == runID }) ?? Schedules.runs().first(where: { $0.id == runID }),
              !run.isRunning, let task = schedules.first(where: { $0.id == run.taskID }), task.notify,
              let p = profiles.first(where: { $0.id == run.profileID }) else { return }
        let title: String
        switch run.status {
        case .succeeded: title = "⏰ \(task.name) finished"
        case .failed: title = "⏰ \(task.name) failed"
        case .stopped, .running: return
        }
        let took = run.finished.map { $0.timeIntervalSince(run.started) }
        let subtitle = [p.displayName, (run.folder as NSString).lastPathComponent, took.map { "took \($0.durationString)" }]
            .compactMap { $0 }.joined(separator: " · ")
        let body = run.status == .failed ? run.error : run.result.map { String($0.prefix(240)) }
        Notifier.shared.post(id: "run-\(run.id)", title: title, subtitle: subtitle, body: body,
                             profileID: p.id, sessionID: run.sessionID ?? "", extra: ["run": run.id])
    }

    // MARK: Agent Inbox

    private func startAgents() {
        Notifier.shared.setUp()
        Notifier.shared.onOpen = { [weak self] profileID, sessionID in
            guard let self, let s = self.agents.first(where: { $0.id == sessionID && $0.profileID == profileID }) else { return }
            self.openAgent(s)
        }
        scanAgents()
        agentTimer = Timer.scheduledTimer(withTimeInterval: 3, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.scanAgents() }
        }
        agentTimer?.tolerance = 1
    }

    func scanAgents() {
        reloadRunsIfChanged()
        guard !agentScanning else { return }
        agentScanning = true
        let profiles = self.profiles
        let scanner = agentScanner
        agentQueue.async { [weak self] in
            let found = scanner.scan(profiles)
            Task { @MainActor in
                guard let self else { return }
                self.agentScanning = false
                let changes = self.agentsLoaded ? AgentInbox.changes(from: self.agents, to: found) : []
                self.agentsLoaded = true
                if found != self.agents { self.agents = found }
                for c in changes { self.pendingAlerts[c.session.id] = (c, Date()) }
                self.flushAlerts()
            }
        }
    }

    /// The Inbox: everything working or waiting on you, and what finished today.
    var inbox: [AgentSession] {
        let today = Calendar.current.startOfDay(for: Date())
        let ids = Set(profiles.map(\.id))
        return agents.filter { s in
            guard ids.contains(s.profileID), !dismissedTurns.contains(s.turnKey) else { return false }
            return s.state != .done || s.lastActivity >= today
        }
    }

    /// Sessions waiting on you: a question, or work to review.
    var attentionCount: Int { inbox.filter { $0.state == .needsYou || $0.state == .review }.count }
    var workingCount: Int { inbox.filter { $0.state == .working }.count }

    func openAgent(_ s: AgentSession) {
        guard let p = profiles.first(where: { $0.id == s.profileID }) else { return }
        Notifier.shared.clear(sessionIDs: [s.id])
        open(s.continueURL, in: p)
    }

    func dismiss(_ sessions: [AgentSession]) {
        var next = dismissedTurns
        for s in sessions { next.insert(s.turnKey) }
        dismissedTurns = next
        // Keep the list from growing forever: only turns still on record matter.
        let live = Set(agents.map(\.turnKey))
        UserDefaults.standard.set(Array(next.filter { live.contains($0) }), forKey: SettingKey.inboxDismissed)
        Notifier.shared.clear(sessionIDs: sessions.map(\.id))
    }

    func setAgentAlerts(_ on: Bool) {
        guard on else {
            agentAlertsOn = false
            UserDefaults.standard.set(false, forKey: SettingKey.agentAlerts)
            return
        }
        Notifier.shared.requestPermission { [weak self] granted in
            guard let self else { return }
            self.agentAlertsOn = granted
            UserDefaults.standard.set(granted, forKey: SettingKey.agentAlerts)
            if !granted {
                self.errorMessage = "macOS has notifications turned off for Claude Profiles. Turn them on in System Settings › Notifications."
            }
        }
    }

    /// Posts alerts for turns that ended, once each is summarized or has
    /// waited long enough.
    private func flushAlerts() {
        guard !pendingAlerts.isEmpty else { return }
        let now = Date()
        for (id, pending) in pendingAlerts {
            guard let s = agents.first(where: { $0.id == id }) else { pendingAlerts[id] = nil; continue }
            if s.state == .working { pendingAlerts[id] = nil; continue }   // you replied already
            guard s.summarized || now.timeIntervalSince(pending.since) > 12 else { continue }
            pendingAlerts[id] = nil
            alert(s, took: pending.change.took)
        }
    }

    private func alert(_ s: AgentSession, took: TimeInterval?) {
        guard agentAlertsOn, let p = profiles.first(where: { $0.id == s.profileID }) else { return }
        // You're already looking at that Claude: it shows the turn itself.
        if !SettingKey.bool(SettingKey.alertsInFront, default: false),
           let pid = running[p.id], NSWorkspace.shared.frontmostApplication?.processIdentifier == pid { return }
        let title: String
        switch s.state {
        case .needsYou: title = "\(s.title) needs you"
        case .review: title = "\(s.title) is ready for review"
        case .done:
            guard SettingKey.bool(SettingKey.alertFinished, default: true), (took ?? 0) >= 20 else { return }
            title = "\(s.title) finished"
        case .working: return
        }
        var subtitle = [p.displayName, s.folderName].compactMap { $0 }.joined(separator: " · ")
        if let took, took >= 60 { subtitle += " · took \(took.durationString)" }
        Notifier.shared.post(id: s.turnKey, title: title, subtitle: subtitle, body: s.detail,
                             profileID: p.id, sessionID: s.id)
    }

    func reveal(_ p: Profile) {
        NSWorkspace.shared.activateFileViewerSelecting([p.dataDir])
    }

    func revealCodeConfig(_ p: Profile) {
        let dir = Paths.claudeCodeDir(p)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([dir])
    }

    func copyLaunchCommand(_ p: Profile) {
        let cmd = "\"\(Paths.executable)\" launch \(p.isDefault ? "default" : p.slug)"
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(cmd, forType: .string)
    }

    func chooseClaudeApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "Choose your Claude Desktop app"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        UserDefaults.standard.set(url.path, forKey: Paths.claudeAppOverrideKey)
        reload()
    }

    func resetClaudeApp() {
        UserDefaults.standard.removeObject(forKey: Paths.claudeAppOverrideKey)
        reload()
    }

    // MARK: URLs

    /// claudeprofiles://launch/<slug> from a launcher fallback, or a claude://
    /// link while routing is on.
    func handle(url: URL) {
        if url.scheme == "claudeprofiles" {
            if url.host == "menu" { MenuBarPanel.open(); return }
            if url.host == "details" {
                if let p = ProfileService.find(url.lastPathComponent, in: profiles) {
                    NSApp.activate(ignoringOtherApps: true)
                    NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.makeKeyAndOrderFront(nil)
                    requestDetails(p)
                }
                return
            }
            let slug = url.host == "launch" ? url.lastPathComponent : (url.host ?? "")
            if let p = ProfileService.find(slug, in: profiles) { launch(p) }
            return
        }
        guard url.scheme == "claude" else { return }
        // Fresh state: the link usually arrives seconds after a launch.
        work.async { [weak self] in
            let profiles = ProfileService.loadProfiles()
            let snap = ProcessScanner.snapshot(for: profiles)
            let signIn = SignIn.states(profiles)
            Task { @MainActor in
                guard let self else { return }
                if profiles != self.profiles { self.profiles = profiles }
                if snap.pids != self.running { self.running = snap.pids }
                if signIn != self.signIn { self.signIn = signIn }
                guard profiles.count > 1 else {
                    if let only = profiles.first { self.open(url, in: only) }
                    return
                }
                LinkPicker.shared.present(url) { [weak self] target in self?.open(url, in: target) }
            }
        }
    }

    func open(_ url: URL, in target: Profile) {
        perform(target.id, { try ProfileService.open(url, in: target) }, then: { [weak self] in self?.afterLaunch() })
    }
}
