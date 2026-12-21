import AppKit
import SwiftUI

/// Everything about one profile: who it's signed in as, how much disk it
/// uses (with cleanup), whether it opens at login, its shortcut and folders.
struct ProfileDetails: View {
    @EnvironmentObject private var store: ProfileStore
    @Environment(\.dismiss) private var dismiss
    let profileID: String

    /// Live copy: the profile can change (color, name) while this is open.
    private var profile: Profile? { store.profiles.first { $0.id == profileID } }

    var body: some View {
        if let p = profile {
            content(p)
        } else {
            VStack(spacing: 12) {
                Text("This profile is gone.").foregroundStyle(.secondary)
                Button("Close") { dismiss() }
            }
            .frame(width: 560, height: 200)
        }
    }

    private func content(_ p: Profile) -> some View {
        VStack(spacing: 0) {
            header(p)
            ScrollView {
                VStack(spacing: 14) {
                    accountSection(p)
                    limitsSection(p)
                    usageSection(p)
                    storageSection(p)
                    startupSection(p)
                    foldersSection(p)
                }
                .padding(20)
            }
            Divider()
            HStack {
                if !p.isDefault {
                    Button("Edit…") {
                        dismiss()
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { store.requestEdit(p) }
                    }
                }
                Spacer()
                Button(store.isRunning(p) ? "Bring to Front" : "Launch") { store.launch(p) }
                Button("Done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
        .frame(width: 580, height: 640)
        .onAppear {
            store.refreshStorage()
            store.refreshLimits(olderThan: 60)
        }
    }

    // MARK: Header

    private func header(_ p: Profile) -> some View {
        let tint = p.color.swatch
        return HStack(alignment: .center, spacing: 16) {
            ProfileIcon(color: p.color, running: store.isRunning(p), busy: store.isBusy(p), size: 64)
            VStack(alignment: .leading, spacing: 6) {
                Text(p.displayName).font(.system(size: 22, weight: .bold))
                Text(store.account(of: p)?.summary ?? (p.note.isEmpty ? "No account details yet" : p.note))
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .textSelection(.enabled)
                FlowLayout(spacing: 6) {
                    if store.isRunning(p) {
                        Chip(text: "Running", symbol: "circle.fill", tint: .green)
                    } else {
                        Chip(text: "Not running", symbol: "circle", tint: .secondary)
                    }
                    switch store.signInState(p) {
                    case .signedIn: Chip(text: "Signed in", symbol: "checkmark.seal.fill", tint: .green)
                    case .signedOut: Chip(text: "Not signed in", symbol: "exclamationmark.circle.fill", tint: .orange)
                    case .unknown: EmptyView()
                    }
                    if let type = store.type(of: p) { TypeBadge(type: type) }
                    if let key = store.globalShortcut(of: p) { Chip(text: key, symbol: "keyboard", tint: .secondary) }
                    if store.opensAtLogin(p) { Chip(text: "Opens at login", symbol: "power", tint: .accentColor) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [tint.opacity(0.26), tint.opacity(0.04)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing))
    }

    // MARK: Sections

    private func accountSection(_ p: Profile) -> some View {
        DetailSection(title: "Account", symbol: "person.crop.circle") {
            if let a = store.account(of: p) {
                DetailRow("Email", a.email, selectable: true)
                if let org = a.organization { DetailRow("Organization", org) }
                if let name = a.name { DetailRow("Name", name) }
                Text("From this profile's Claude Code sign-in.")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
            } else {
                Text(store.signInState(p) == .signedOut
                     ? "Not signed in. Launch the profile and sign in; the sign-in link opens here."
                     : "Sign in to the Code tab once and the account shows here.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
    }

    private func limitsSection(_ p: Profile) -> some View {
        DetailSection(title: "Plan Limits", symbol: "gauge.with.needle") {
            if !store.limitsEnabled {
                Text(LimitsCopy.pitch).font(.system(size: 12.5))
                Text(LimitsCopy.privacy).font(.system(size: 11)).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
                Button("Show Limits") { store.setLimitsEnabled(true) }
                    .controlSize(.small)
            } else if let limits = store.limits[p.id] {
                LimitsBreakdown(limits: limits)
                HStack {
                    if let problem = store.limitProblem(of: p) {
                        Label(problem.message, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 11)).foregroundStyle(.orange)
                            .lineLimit(2)
                    } else if let blocking = limits.current(at: Date()).blocking, let other = store.roomiest(excluding: p.id) {
                        Label("\(blocking.title) reached. \(other.displayName) has room.", systemImage: "arrow.triangle.swap")
                            .font(.system(size: 11)).foregroundStyle(.secondary)
                        Button("Open \(other.displayName)") { store.launch(other) }
                            .controlSize(.small)
                    }
                    Spacer()
                    LimitsFreshness(fetchedAt: limits.fetchedAt)
                }
            } else {
                HStack {
                    Text(store.limitsNote(of: p) ?? "No limits reported yet.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    Spacer()
                    LimitsFreshness(fetchedAt: nil)
                }
            }
        }
    }

    private func usageSection(_ p: Profile) -> some View {
        let week = store.insights.stats(ActivityLog.dayKeys(count: 7, ending: Date()))[p.id] ?? DayStats()
        return DetailSection(title: "Usage", symbol: "gauge.with.dots.needle.33percent") {
            HStack(spacing: 12) {
                UsageTile(title: "Today", value: store.todaySeconds(of: p).durationString)
                UsageTile(title: "Last 7 days", value: week.active.durationString)
                UsageTile(title: "Prompts (7d)", value: "\(week.prompts)")
                if let u = store.usage(of: p) {
                    UsageTile(title: "Memory", value: u.memory.byteString)
                    UsageTile(title: "CPU", value: "\(Int(u.cpu))%")
                } else {
                    UsageTile(title: "Memory", value: "—")
                    UsageTile(title: "CPU", value: "—")
                }
            }
            Text(store.isRunning(p)
                 ? "Time counts Claude Code activity and time its window was in front. Memory and CPU include every window, helper and Claude Code session it runs."
                 : "Time counts Claude Code activity and time its window was in front. Memory and CPU show while it runs.")
                .font(.system(size: 11)).foregroundStyle(.tertiary)
        }
    }

    private func storageSection(_ p: Profile) -> some View {
        DetailSection(title: "Storage", symbol: "internaldrive") {
            if let r = store.storage[p.id] {
                HStack(alignment: .firstTextBaseline) {
                    Text(r.total.byteString).font(.system(size: 20, weight: .semibold)).monospacedDigit()
                    Text("on disk").foregroundStyle(.secondary)
                    Spacer()
                }
                StorageBar(report: r)
                HStack(spacing: 14) {
                    Legend(color: .purple, label: "Claude VM", value: r.vm)
                    Legend(color: .blue, label: "Claude Code", value: r.code)
                    Legend(color: .orange, label: "Caches", value: r.caches)
                    Legend(color: .gray, label: "Other", value: r.other)
                }
                Divider().padding(.vertical, 2)
                HStack(spacing: 10) {
                    Button("Clear Caches") { store.clearCaches(p) }
                        .disabled(store.isRunning(p) || r.caches == 0 || store.isBusy(p))
                    Text(store.isRunning(p) ? "Quit the profile to clear its caches." : "Claude rebuilds them as needed.")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                    Spacer()
                }
                if store.profiles.count > 1 { vmSharingRow }
            } else {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Measuring…").foregroundStyle(.secondary)
                }
            }
        }
    }

    @ViewBuilder
    private var vmSharingRow: some View {
        let e = store.vmEstimate
        HStack(spacing: 10) {
            if let progress = store.reclaimProgress {
                ProgressView(value: progress).frame(width: 140)
                Text("Sharing VM files… \(Int(progress * 100))%").font(.system(size: 11)).foregroundStyle(.secondary)
            } else if e.reclaimable > 0 {
                Image(systemName: "sparkles").foregroundStyle(Color.accentColor)
                Text("Up to \(e.reclaimable.byteString) can be freed by sharing Claude's VM between profiles.")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer()
                Button("Free Up…") { store.reclaimSpace() }
            } else if e.shared > 0 {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                Text("Claude's VM files are shared between profiles (\(e.shared.byteString) saved).")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
        }
    }

    private func startupSection(_ p: Profile) -> some View {
        DetailSection(title: "Startup & Shortcut", symbol: "bolt") {
            Toggle("Open when I log in", isOn: Binding(get: { store.opensAtLogin(p) },
                                                         set: { store.setOpensAtLogin(p, $0) }))
            if store.opensAtLogin(p) && !LoginItem.isEnabled {
                Text("Turn on “Open at login” in Settings too, so Claude Profiles is there to open it.")
                    .font(.system(size: 11)).foregroundStyle(.orange)
            }
            let effective = store.shortcuts.effective(for: p, profiles: store.profiles)
            HStack(alignment: .center) {
                Text("Shortcut").foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
                ShortcutRecorder(combo: effective?.combo, inherited: effective?.positional == true, placeholder: "None") {
                    store.setShortcut($0, for: .profile(p.id))
                }
                Text(effective == nil ? "Record one to open it from any app"
                     : effective!.positional ? "From any app, by its place in your order" : "From any app")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            .font(.system(size: 12.5))
        }
    }

    private func foldersSection(_ p: Profile) -> some View {
        DetailSection(title: "Details", symbol: "folder") {
            if let created = p.createdAt { DetailRow("Created", created.formatted(date: .abbreviated, time: .shortened)) }
            DetailRow("Last used", p.lastUsed.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never")
            PathRow(label: "Data", url: p.dataDir)
            if !p.isDefault {
                DetailRow("Code data", p.claudeCode == .shared ? "Shared with your main Claude (~/.claude)" : "Separate (its own folder)")
            }
            PathRow(label: "Claude Code", url: Paths.claudeCodeDir(p))
            if !p.isDefault { PathRow(label: "App copy", url: Paths.clone(p.slug)) }
        }
    }
}

// MARK: - Pieces

private struct UsageTile: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 10.5)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 16, weight: .semibold)).monospacedDigit().lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DetailSection<Content: View>: View {
    let title: String
    let symbol: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 8) { content }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.primary.opacity(0.04)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}

private struct DetailRow: View {
    let label: String
    let value: String
    var selectable = false

    init(_ label: String, _ value: String, selectable: Bool = false) {
        self.label = label
        self.value = value
        self.selectable = selectable
    }

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            if selectable { Text(value).textSelection(.enabled) } else { Text(value) }
            Spacer(minLength: 0)
        }
        .font(.system(size: 12.5))
    }
}

private struct PathRow: View {
    let label: String
    let url: URL

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary).frame(width: 96, alignment: .leading)
            Text(url.path.replacingOccurrences(of: Paths.home.path, with: "~"))
                .font(.system(size: 11, design: .monospaced))
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: 4)
            Button {
                if FileManager.default.fileExists(atPath: url.path) {
                    NSWorkspace.shared.activateFileViewerSelecting([url])
                }
            } label: { Image(systemName: "arrow.right.circle.fill") }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .help("Show in Finder")
                .accessibilityLabel("Show \(label) in Finder")
                .disabled(!FileManager.default.fileExists(atPath: url.path))
        }
        .font(.system(size: 12.5))
    }
}

private struct Chip: View {
    let text: String
    let symbol: String
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol).font(.system(size: 8, weight: .bold))
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8).padding(.vertical, 3)
        .foregroundStyle(tint)
        .background(Capsule().fill(tint.opacity(0.14)))
    }
}

struct StorageBar: View {
    let report: StorageReport

    var body: some View {
        GeometryReader { geo in
            let total = max(1, Double(report.total))
            HStack(spacing: 2) {
                ForEach(segments, id: \.0) { _, value, color in
                    if value > 0 {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(color.gradient)
                            .frame(width: max(3, geo.size.width * Double(value) / total))
                    }
                }
            }
        }
        .frame(height: 12)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .accessibilityElement()
        .accessibilityLabel("Storage: \(report.total.byteString)")
    }

    private var segments: [(String, Int64, Color)] {
        [("vm", report.vm, .purple), ("code", report.code, .blue),
         ("cache", report.caches, .orange), ("other", report.other, .gray)]
    }
}

private struct Legend: View {
    let color: Color
    let label: String
    let value: Int64

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(label).foregroundStyle(.secondary)
            Text(value.byteString).monospacedDigit()
        }
        .font(.system(size: 11))
        .lineLimit(1)
    }
}
