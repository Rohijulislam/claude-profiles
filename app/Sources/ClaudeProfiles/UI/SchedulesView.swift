import AppKit
import SwiftUI

// Scheduled prompts: the list, each schedule's runs and results, and the
// editor. See Schedules and ScheduleRunner for how they run.

struct SchedulesView: View {
    @EnvironmentObject private var store: ProfileStore
    @State private var editing: ScheduledPrompt?
    @State private var expanded: Set<String> = []
    @State private var deleting: ScheduledPrompt?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                setup
                if store.schedules.isEmpty {
                    empty
                } else {
                    ForEach(store.schedules.sorted(by: order)) { task in
                        ScheduleCard(task: task, expanded: expanded.contains(task.id),
                                     toggle: { withAnimation(.easeOut(duration: 0.18)) { expanded.formSymmetricDifference([task.id]) } },
                                     edit: { editing = task },
                                     delete: { deleting = task })
                            .id(task.id)
                    }
                }
            }
            .padding(24)
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button { editing = store.newScheduleDraft() } label: { Label("New Schedule", systemImage: "plus") }
                    .help("Schedule a prompt")
            }
        }
        .sheet(item: $editing) { task in
            ScheduleEditor(task: task, isNew: !store.schedules.contains { $0.id == task.id })
                .environmentObject(store)
        }
        .alert("Delete “\(deleting?.name ?? "")”?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })) {
            Button("Delete", role: .destructive) { if let t = deleting { store.deleteSchedule(t) }; deleting = nil }
            Button("Cancel", role: .cancel) { deleting = nil }
        } message: {
            Text("The schedule and its run history are removed. Conversations stay in Claude Code.")
        }
        .onAppear {
            store.refreshCLIAuth()
            store.reloadRuns()
            if let draft = store.scheduleDraft { editing = draft; store.scheduleDraft = nil }
        }
        .onChange(of: store.scheduleDraft) { draft in
            if let draft { editing = draft; store.scheduleDraft = nil }
        }
        .onChange(of: store.runRequest) { id in
            guard let id, let run = store.scheduleRuns.first(where: { $0.id == id }) else { return }
            expanded.insert(run.taskID)
            store.runRequest = nil
        }
    }

    private func order(_ a: ScheduledPrompt, _ b: ScheduledPrompt) -> Bool {
        let now = Date()
        let na = a.enabled ? a.schedule.next(after: now) : nil
        let nb = b.enabled ? b.schedule.next(after: now) : nil
        switch (na, nb) {
        case let (x?, y?): return x < y
        case (_?, nil): return true
        case (nil, _?): return false
        default: return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("Schedules").font(.system(size: 24, weight: .bold))
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                Text(summary(ctx.date)).font(.system(size: 13)).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }

    private func summary(_ now: Date) -> String {
        let active = store.schedules.filter(\.enabled)
        guard !active.isEmpty else { return store.schedules.isEmpty ? "Run a prompt on a project at a set time" : "All paused" }
        var parts = ["\(active.count) active"]
        if store.runningCount > 0 { parts.append("\(store.runningCount) running") }
        if let (t, d) = active.compactMap({ t in t.schedule.next(after: now).map { (t, $0) } }).min(by: { $0.1 < $1.1 }) {
            parts.append("next: \(t.name), \(ResetTime.back(d, now: now))")
        }
        return parts.joined(separator: " · ")
    }

    /// Which accounts can run unattended, with a one-click sign-in for the rest.
    @ViewBuilder
    private var setup: some View {
        let used = Set(store.schedules.map(\.profileID))
        let candidates = store.profiles.filter { used.contains($0.id) || store.signInState($0) == .signedIn }
        let missing = candidates.filter { store.cliAuth[$0.id]?.loggedIn != true }
        if store.cliChecked && !missing.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill").foregroundStyle(.orange)
                    Text("One-time setup: scheduled prompts run Claude Code on their own, so each account signs in to it once.")
                        .font(.system(size: 12.5))
                    Spacer()
                    Button("Check Again") { store.refreshCLIAuth() }.controlSize(.small)
                }
                ForEach(candidates) { p in
                    let auth = store.cliAuth[p.id]
                    HStack(spacing: 8) {
                        Circle().fill(p.color.swatch).frame(width: 9, height: 9)
                        Text(p.displayName).font(.system(size: 12.5, weight: .semibold))
                        if auth?.loggedIn == true {
                            Label("Ready" + (auth?.email.map { " as \($0)" } ?? ""), systemImage: "checkmark.circle.fill")
                                .font(.system(size: 12)).foregroundStyle(.green)
                            if let mine = store.account(of: p)?.email, let theirs = auth?.email, mine.lowercased() != theirs.lowercased() {
                                Text("(Claude here uses \(mine))").font(.system(size: 11)).foregroundStyle(.orange)
                            }
                        } else {
                            Text("Not signed in for scheduled runs").font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if auth?.loggedIn != true {
                            Button("Set Up…") { store.signInForSchedules(p) }
                                .controlSize(.small)
                                .help("Opens Terminal to sign Claude Code in as \(store.account(of: p)?.email ?? p.displayName)")
                        }
                    }
                }
            }
            .padding(12)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.orange.opacity(0.07)))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.orange.opacity(0.2)))
        }
    }

    private var empty: some View {
        VStack(spacing: 14) {
            Image(systemName: "calendar.badge.clock")
                .font(.system(size: 42, weight: .light)).foregroundStyle(.tertiary)
            Text("Run a prompt at a set time").font(.title3.weight(.semibold))
            Text("Pick a project, an account and a time. Claude Code runs it then, even with this window closed, and keeps the answer here. Missed while your Mac slept? It runs when it wakes.")
                .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 460)
            HStack(spacing: 8) {
                ForEach(ScheduleIdeas.all, id: \.name) { idea in
                    Button {
                        editing = store.newScheduleDraft(idea: idea)
                    } label: {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(idea.name).font(.system(size: 12, weight: .semibold))
                            Text(idea.when).font(.system(size: 11)).foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .frame(width: 180, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.05)))
                    }
                    .buttonStyle(.plain)
                }
            }
            Button { editing = store.newScheduleDraft() } label: { Label("New Schedule", systemImage: "plus") }
                .buttonStyle(.borderedProminent).controlSize(.large)
        }
        .frame(maxWidth: .infinity, minHeight: 360)
    }
}

/// Starting points for the empty screen.
enum ScheduleIdeas {
    struct Idea { let name: String; let when: String; let prompt: String; let schedule: Schedule; let permission: RunPermission }
    static let all: [Idea] = [
        Idea(name: "Morning briefing", when: "Weekdays at 9:00",
             prompt: "Summarize what changed in this project since yesterday (git log and diffs): what was done, anything risky, and what to look at first today.",
             schedule: .weekdays(hour: 9, minute: 0), permission: .readOnly),
        Idea(name: "Nightly test run", when: "Every day at 23:00",
             prompt: "Run the test suite. If anything fails, find the cause and fix it, then run the tests again. Finish with a short report.",
             schedule: .daily(hour: 23, minute: 0), permission: .auto),
        Idea(name: "Weekly dependency check", when: "Fridays at 16:00",
             prompt: "Check this project's dependencies for outdated or vulnerable packages. List what should be updated and why, most important first. Don't change anything.",
             schedule: .weekly(weekday: 6, hour: 16, minute: 0), permission: .readOnly),
    ]
}

struct ScheduleCard: View {
    @EnvironmentObject private var store: ProfileStore
    let task: ScheduledPrompt
    let expanded: Bool
    let toggle: () -> Void
    let edit: () -> Void
    let delete: () -> Void
    @State private var hovering = false

    private var profile: Profile? { store.profiles.first { $0.id == task.profileID } }
    private var runs: [ScheduleRun] { store.runs(of: task) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill((profile?.color.swatch ?? .accentColor).opacity(task.enabled ? 0.18 : 0.08))
                    Image(systemName: runs.first?.isRunning == true ? "bolt.fill" : "alarm")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(task.enabled ? (profile?.color.swatch ?? .accentColor) : .secondary)
                }
                .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.name).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                    Text(meta).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                    Text(task.prompt).font(.system(size: 12)).foregroundStyle(.primary.opacity(0.8)).lineLimit(2)
                        .padding(.top, 2)
                }
                Spacer(minLength: 10)
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 8) {
                        if let running = runs.first(where: \.isRunning) {
                            Button("Stop") { store.stopRun(running) }.controlSize(.small)
                        } else {
                            Button("Run Now") { store.runNow(task) }.controlSize(.small)
                                .help("Run it now, outside its schedule")
                        }
                        Toggle("", isOn: Binding(get: { task.enabled }, set: { store.setEnabled(task, $0) }))
                            .toggleStyle(.switch).controlSize(.small).labelsHidden()
                            .help(task.enabled ? "Pause this schedule" : "Turn this schedule on")
                        Menu {
                            Button("Edit…", action: edit)
                            Button("Duplicate") {
                                var copy = task
                                copy.id = UUID().uuidString
                                copy.name += " copy"
                                copy.createdAt = Date()
                                store.saveSchedule(copy)
                            }
                            Divider()
                            Button("Show Folder in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: task.folder)]) }
                            Divider()
                            Button("Delete…", role: .destructive, action: delete)
                        } label: {
                            Image(systemName: "ellipsis")
                        }
                        .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    }
                    timing
                }
            }
            if let last = runs.first {
                RunSummary(run: last, compact: !expanded)
            }
            if expanded && runs.count > 1 {
                VStack(alignment: .leading, spacing: 6) {
                    Text("EARLIER RUNS").font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    ForEach(runs.dropFirst().prefix(20)) { RunSummary(run: $0, compact: true) }
                }
            }
            if runs.count > 1 || (runs.first?.result?.count ?? 0) > 200 {
                Button(expanded ? "Show less" : "Show more" + (runs.count > 1 ? " · \(runs.count) runs" : "")) { toggle() }
                    .buttonStyle(.borderless).font(.system(size: 11.5))
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
            .strokeBorder(Color(nsColor: .separatorColor).opacity(hovering ? 1 : 0.6)))
        .opacity(task.enabled || runs.first?.isRunning == true ? 1 : 0.75)
        .onHover { hovering = $0 }
        .onTapGesture(count: 2, perform: edit)
        .contextMenu {
            Button("Edit…", action: edit)
            Button("Run Now") { store.runNow(task) }
            Button(task.enabled ? "Pause" : "Resume") { store.setEnabled(task, !task.enabled) }
            Divider()
            Button("Delete…", role: .destructive, action: delete)
        }
    }

    private var meta: String {
        [profile?.displayName ?? "Missing profile", (task.folder as NSString).lastPathComponent, task.schedule.summary,
         task.permission.title, task.model.map { $0.capitalized }]
            .compactMap { $0 }.joined(separator: " · ")
    }

    private var timing: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            Group {
                if !task.enabled {
                    Text(task.schedule.isOnce && runs.contains { !$0.manual } ? "Done" : "Paused")
                } else if let next = task.schedule.next(after: ctx.date) {
                    Text("Next \(Self.when(next, now: ctx.date))")
                } else {
                    Text("No upcoming run")
                }
            }
            .font(.system(size: 11)).foregroundStyle(.secondary)
        }
    }

    static func when(_ d: Date, now: Date) -> String {
        let cal = Calendar.current
        let time = d.formatted(date: .omitted, time: .shortened)
        let day: String
        if cal.isDateInToday(d) { day = "today" }
        else if cal.isDateInTomorrow(d) { day = "tomorrow" }
        else { day = d.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()) }
        let gap = d.timeIntervalSince(now)
        return "\(day) at \(time)" + (gap < 86_400 ? " (\(ResetTime.back(d, now: now)))" : "")
    }
}

/// One run: how it went, Claude's answer, and ways to continue it.
struct RunSummary: View {
    @EnvironmentObject private var store: ProfileStore
    let run: ScheduleRun
    let compact: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                status
                Text(headline).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                Spacer()
                // Only a conversation that got going is worth continuing.
                if run.sessionID != nil && !run.isRunning && (run.status == .succeeded || (run.turns ?? 0) > 1) {
                    Button("Continue in Claude") { store.openRunInClaude(run) }
                        .buttonStyle(.borderless).font(.system(size: 11.5))
                        .help("Open this conversation in the profile's Claude app")
                    Button("Terminal") { store.resumeInTerminal(run) }
                        .buttonStyle(.borderless).font(.system(size: 11.5))
                        .help("Continue it with claude --resume in Terminal")
                }
                Button {
                    NSWorkspace.shared.open(run.logURL)
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                }
                .buttonStyle(.borderless).font(.system(size: 11.5))
                .help("Open the full log")
            }
            if let error = run.error, run.status != .succeeded {
                Text(error).font(.system(size: 12)).foregroundStyle(run.status == .stopped ? Color.secondary : Color.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
            }
            if let result = run.result, !result.isEmpty {
                Text(compact ? String(result.prefix(220)) + (result.count > 220 ? "…" : "") : result)
                    .font(.system(size: 12))
                    .lineLimit(compact ? 3 : nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.04)))
            }
        }
    }

    @ViewBuilder
    private var status: some View {
        switch run.status {
        case .running:
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                HStack(spacing: 5) {
                    ProgressView().controlSize(.mini)
                    Text("Running " + AgentCard.elapsed(ctx.date.timeIntervalSince(run.started))).monospacedDigit()
                }
                .font(.system(size: 11.5, weight: .medium)).foregroundStyle(.blue)
            }
        case .succeeded:
            Label("Done", systemImage: "checkmark.circle.fill").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.green)
        case .failed:
            Label("Failed", systemImage: "xmark.octagon.fill").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.red)
        case .stopped:
            Label("Stopped", systemImage: "stop.circle.fill").font(.system(size: 11.5, weight: .medium)).foregroundStyle(.secondary)
        }
    }

    private var headline: String {
        var parts = [(run.manual ? "Run now " : "Scheduled ") + RelativeTime.short(run.started).lowercased()]
        if let f = run.finished { parts.append("took " + max(1, f.timeIntervalSince(run.started)).durationString) }
        if let t = run.turns { parts.append("\(t) turn\(t == 1 ? "" : "s")") }
        return parts.joined(separator: " · ")
    }
}

struct ScheduleEditor: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss
    @State var task: ScheduledPrompt
    let isNew: Bool
    @State private var kind = Kind.weekdays
    @State private var time = Date()
    @State private var day = Date()
    @State private var weekday = 2
    @State private var folders: [String] = []

    enum Kind: String, CaseIterable, Identifiable {
        case once, daily, weekdays, weekly
        var id: String { rawValue }
        var title: String { rawValue == "once" ? "Once" : rawValue.capitalized }
    }

    private static let models: [(String?, String)] = [(nil, "Account default"), ("opus", "Opus"), ("sonnet", "Sonnet"), ("fable", "Fable")]

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Image(systemName: "calendar.badge.clock").font(.system(size: 20)).foregroundStyle(Color.accentColor)
                Text(isNew ? "New Schedule" : "Edit Schedule").font(.system(size: 17, weight: .semibold))
                Spacer()
            }
            .padding(.horizontal, 22).padding(.top, 18).padding(.bottom, 10)
            Form {
                Section {
                    TextField("Name", text: $task.name, prompt: Text("Morning briefing"))
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Prompt").font(.system(size: 12)).foregroundStyle(.secondary)
                        TextEditor(text: $task.prompt)
                            .font(.system(size: 13))
                            .frame(minHeight: 96)
                            .scrollContentBackground(.hidden)
                            .padding(6)
                            .background(RoundedRectangle(cornerRadius: 7).fill(Color(nsColor: .textBackgroundColor)))
                            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Color(nsColor: .separatorColor)))
                    }
                }
                Section {
                    Picker("Account", selection: $task.profileID) {
                        ForEach(store.profiles) { p in
                            Text(p.displayName + (store.account(of: p).map { " · \($0.email)" } ?? "")).tag(p.id)
                        }
                    }
                    if let p = store.profiles.first(where: { $0.id == task.profileID }), store.cliChecked,
                       store.cliAuth[p.id]?.loggedIn != true {
                        HStack {
                            Label("Claude Code isn't signed in for \(p.displayName) yet.", systemImage: "key.fill")
                                .font(.system(size: 11.5)).foregroundStyle(.orange)
                            Spacer()
                            Button("Set Up…") { store.signInForSchedules(p) }.controlSize(.small)
                        }
                    }
                    LabeledContent("Project folder") {
                        HStack {
                            Picker("", selection: $task.folder) {
                                if task.folder.isEmpty { Text("Choose a folder").tag("") }
                                ForEach(folders, id: \.self) { f in Text((f as NSString).lastPathComponent).tag(f) }
                            }
                            .labelsHidden()
                            Button("Choose…", action: chooseFolder)
                        }
                    }
                }
                Section("When") {
                    Picker("Repeat", selection: $kind) {
                        ForEach(Kind.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if kind == .once {
                        DatePicker("Date and time", selection: $day, in: Date()..., displayedComponents: [.date, .hourAndMinute])
                    } else {
                        if kind == .weekly {
                            Picker("Day", selection: $weekday) {
                                ForEach(1...7, id: \.self) { Text(Calendar.current.weekdaySymbols[$0 - 1]).tag($0) }
                            }
                        }
                        DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                    }
                    Toggle("If the Mac is asleep or off then, run when it's back", isOn: $task.catchUp)
                }
                Section {
                    Picker("Permissions", selection: $task.permission) {
                        ForEach(RunPermission.allCases) { p in Text(p.title).tag(p) }
                    }
                    .pickerStyle(.segmented)
                    Text(task.permission.detail).font(.system(size: 11.5)).foregroundStyle(.secondary)
                    Picker("Model", selection: $task.model) {
                        ForEach(Self.models, id: \.1) { Text($0.1).tag($0.0) }
                    }
                    Stepper("Stop after \(task.maxMinutes) minutes", value: $task.maxMinutes, in: 5...480, step: 5)
                    Toggle("Notify me when it finishes", isOn: $task.notify)
                }
            }
            .formStyle(.grouped)
            Divider()
            HStack {
                Text(nextText).font(.system(size: 12)).foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(isNew ? "Schedule" : "Save") { save() }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
                    .disabled(!valid)
            }
            .padding(.horizontal, 22).padding(.vertical, 14)
        }
        .frame(width: 600, height: 720)
        .onAppear(perform: load)
        // Escape always cancels. Without this, Escape in the Name field ends
        // editing as a submit, and the sheet's default button saved it.
        .onExitCommand { dismiss() }
    }

    private var valid: Bool {
        !task.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && FileManager.default.fileExists(atPath: task.folder)
            && store.profiles.contains { $0.id == task.profileID }
    }

    private var schedule: Schedule {
        let c = Calendar.current.dateComponents([.hour, .minute], from: time)
        let h = c.hour ?? 9, m = c.minute ?? 0
        switch kind {
        case .once: return .once(day)
        case .daily: return .daily(hour: h, minute: m)
        case .weekdays: return .weekdays(hour: h, minute: m)
        case .weekly: return .weekly(weekday: weekday, hour: h, minute: m)
        }
    }

    private var nextText: String {
        guard let next = schedule.next(after: Date()) else { return "That time has passed" }
        return "Runs " + ScheduleCard.when(next, now: Date())
    }

    private func load() {
        folders = AskModel.recentFolders(store)
        if !task.folder.isEmpty && !folders.contains(task.folder) { folders.insert(task.folder, at: 0) }
        if task.folder.isEmpty, let first = folders.first { task.folder = first }
        let cal = Calendar.current
        switch task.schedule {
        case .once(let d): kind = .once; day = d; time = d
        case .daily(let h, let m): kind = .daily; time = cal.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
        case .weekdays(let h, let m): kind = .weekdays; time = cal.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
        case .weekly(let w, let h, let m): kind = .weekly; weekday = w; time = cal.date(bySettingHour: h, minute: m, second: 0, of: Date()) ?? Date()
        }
        if kind != .once {
            day = cal.date(bySettingHour: cal.component(.hour, from: time), minute: cal.component(.minute, from: time), second: 0, of: Date())
                .flatMap { $0 > Date() ? $0 : cal.date(byAdding: .day, value: 1, to: $0) } ?? Date()
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use Folder"
        if !task.folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: task.folder) }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        if !folders.contains(url.path) { folders.insert(url.path, at: 0) }
        task.folder = url.path
    }

    private func save() {
        var t = task
        t.prompt = t.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        t.name = t.name.trimmingCharacters(in: .whitespaces)
        if t.name.isEmpty { t.name = String(t.prompt.split(separator: " ").prefix(5).joined(separator: " ")) }
        let changedTiming = t.schedule != schedule
        t.schedule = schedule
        // A new or retimed schedule counts from now: it never fires for times
        // already past.
        if isNew || changedTiming { t.createdAt = Date() }
        if case .once = t.schedule { t.enabled = true }
        store.saveSchedule(t)
        dismiss()
    }
}
