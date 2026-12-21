import AppKit
import Charts
import SwiftUI
import UniformTypeIdentifiers

enum ActivityRange: String, CaseIterable, Identifiable {
    case today, week, month
    var id: String { rawValue }
    var days: Int { self == .today ? 1 : self == .week ? 7 : 30 }
    var title: String { self == .today ? "Today" : self == .week ? "7 Days" : "30 Days" }
    var previousLabel: String { self == .today ? "yesterday" : self == .week ? "previous 7 days" : "previous 30 days" }
}

enum ActivityMetric: String, CaseIterable, Identifiable {
    case time, prompts, tokens
    var id: String { rawValue }
    var title: String { self == .time ? "Active Time" : self == .prompts ? "Prompts" : "Tokens" }
}

/// Where the time and effort went, per profile: active time (Claude Code
/// activity merged with time the window was in front), prompts you sent,
/// tokens Claude wrote, sessions and projects. History comes from Claude
/// Code's own records, so it's there from day one.
struct ActivityView: View {
    @EnvironmentObject private var store: ProfileStore
    @AppStorage("activityRange") private var range = ActivityRange.week
    @AppStorage("activityMetric") private var metric = ActivityMetric.time
    @State private var hoveredKey: String?
    @State private var confirmClear = false

    private var keys: [String] { ActivityLog.dayKeys(count: range.days, ending: Date()) }

    private var previousKeys: [String] {
        let end = Calendar.current.date(byAdding: .day, value: -range.days, to: Date()) ?? Date()
        return ActivityLog.dayKeys(count: range.days, ending: end)
    }

    private struct Row: Identifiable {
        let id: String
        let name: String
        let color: ProfileColor
        let profile: Profile?
        let stats: DayStats
    }

    private var rows: [Row] {
        store.insights.stats(keys)
            .filter { $0.value.active >= 1 || $0.value.prompts > 0 }
            .map { id, d in
                let p = store.profiles.first { $0.id == id }
                return Row(id: id, name: p?.displayName ?? "Removed profile",
                           color: p?.color ?? ProfileColor.named("graphite"), profile: p, stats: d)
            }
            .sorted { $0.stats.active > $1.stats.active }
    }

    private func sum(_ stats: [String: DayStats]) -> DayStats {
        stats.values.reduce(into: DayStats()) { t, d in
            t.active += d.active; t.prompts += d.prompts; t.tokens += d.tokens; t.sessions += d.sessions
        }
    }

    var body: some View {
        let total = sum(store.insights.stats(keys))
        let previous = sum(store.insights.stats(previousKeys))
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                if let progress = store.insightsProgress, store.insights.builtAt == .distantPast {
                    loading(progress)
                } else if total.active < 1 && total.prompts == 0 {
                    EmptyState(symbol: "chart.bar.xaxis", title: "Nothing in this range",
                               message: "Activity counts Claude Code sessions and the time each profile's window is in front.") {
                        EmptyView()
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 40)
                } else {
                    tiles(total, previous)
                    chartCard
                    breakdown(total)
                    HStack(alignment: .top, spacing: 14) {
                        projectsCard
                        hoursCard
                    }
                    sessionsCard
                }
                Text("Active time merges Claude Code activity (from its session history: gaps over 5 minutes end a stretch) with the time a profile's window was in front while you were at the Mac, so nothing counts twice. Prompts are messages you typed; tokens are what Claude wrote. Everything stays on this Mac.")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(24)
        }
        .navigationTitle("Activity")
        .onAppear {
            store.publishActivity()
            store.refreshInsights()
        }
        .confirmationDialog("Clear the window-time log?", isPresented: $confirmClear) {
            Button("Clear Window Time", role: .destructive) { store.resetActivity() }
        } message: {
            Text("Time counted from profile windows is deleted. Claude Code history comes from Claude's own files and isn't touched.")
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Activity").font(.system(size: 26, weight: .bold))
                Text(rangeLabel).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            Spacer()
            Picker("Range", selection: $range) {
                ForEach(ActivityRange.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 240)
            Menu {
                Button("Export CSV…", action: exportCSV)
                Button("Refresh Now") { store.refreshInsights() }
                Divider()
                Button("Clear Window Time…") { confirmClear = true }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Export, refresh or clear")
        }
    }

    private var rangeLabel: String {
        guard let first = keys.first.flatMap(ActivityLog.date), let last = keys.last.flatMap(ActivityLog.date) else { return "" }
        if range == .today { return last.formatted(date: .complete, time: .omitted) }
        return "\(first.formatted(.dateTime.month(.abbreviated).day())) – \(last.formatted(.dateTime.month(.abbreviated).day()))"
    }

    private func loading(_ progress: Double) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Reading your Claude Code history…").font(.system(size: 14, weight: .semibold))
            ProgressView(value: progress)
            Text("This happens once; after that only new activity is read.")
                .font(.system(size: 11)).foregroundStyle(.secondary)
        }
        .padding(16)
        .cardBackground()
    }

    // MARK: Tiles

    private func tiles(_ t: DayStats, _ p: DayStats) -> some View {
        HStack(spacing: 12) {
            StatTile(title: "Active time", value: t.active.durationString,
                     change: change(t.active, p.active), against: range.previousLabel)
            StatTile(title: "Prompts", value: "\(t.prompts)",
                     change: change(Double(t.prompts), Double(p.prompts)), against: range.previousLabel)
            StatTile(title: "Tokens written", value: t.tokens.compactString,
                     change: change(Double(t.tokens), Double(p.tokens)), against: range.previousLabel)
            StatTile(title: "Sessions", value: "\(sessionCount)",
                     change: nil, against: "\(store.insights.projects(in: keys).count) projects")
        }
    }

    /// Sessions active in range (a session over two days counts once).
    private var sessionCount: Int { store.insights.sessions(in: keys).count }

    private func change(_ now: Double, _ before: Double) -> Double? {
        before > 0 ? (now - before) / before : nil
    }

    // MARK: Chart

    private struct Point: Identifiable {
        let id = UUID()
        let key: String
        let x: Date
        let name: String
        let value: Double
    }

    private func value(_ d: DayStats) -> Double {
        switch metric {
        case .time: return d.active / (unitIsMinutes ? 60 : 3600)
        case .prompts: return Double(d.prompts)
        case .tokens: return Double(d.tokens) / 1000
        }
    }

    private var busiest: Double {
        keys.map { k in (store.insights.days[k] ?? [:]).values.reduce(0) { $0 + $1.active } }.max() ?? 0
    }

    private var unitIsMinutes: Bool { busiest < 2 * 3600 }

    private var yLabel: String {
        switch metric {
        case .time: return unitIsMinutes ? "Minutes" : "Hours"
        case .prompts: return "Prompts"
        case .tokens: return "Tokens (K)"
        }
    }

    /// Today: by hour. Otherwise: by day.
    private var points: [Point] {
        if range == .today {
            let start = Calendar.current.startOfDay(for: Date())
            return rows.flatMap { r -> [Point] in
                let hours = Spans.byHour(store.insights.spans[r.id] ?? [], from: start.timeIntervalSince1970,
                                         to: start.timeIntervalSince1970 + 86_400)
                return hours.enumerated().compactMap { h, secs in
                    secs >= 1 ? Point(key: "\(h)", x: start.addingTimeInterval(Double(h) * 3600), name: r.name, value: secs / 60) : nil
                }
            }
        }
        return keys.flatMap { k -> [Point] in
            guard let day = ActivityLog.date(k) else { return [] }
            return rows.compactMap { r in
                guard let d = store.insights.days[k]?[r.id] else { return nil }
                let v = value(d)
                return v > 0 ? Point(key: k, x: day, name: r.name, value: v) : nil
            }
        }
    }

    private var xDomain: ClosedRange<Date> {
        if range == .today {
            let start = Calendar.current.startOfDay(for: Date())
            return start...start.addingTimeInterval(86_400)
        }
        let first = keys.first.flatMap(ActivityLog.date) ?? Date()
        let last = keys.last.flatMap(ActivityLog.date) ?? Date()
        return first...(Calendar.current.date(byAdding: .day, value: 1, to: last) ?? last)
    }

    /// Color follows the profile, in window order.
    private var colorScale: (domain: [String], range: [Color]) {
        let ordered = rows.sorted { a, b in
            (store.profiles.firstIndex { $0.id == a.id } ?? .max) < (store.profiles.firstIndex { $0.id == b.id } ?? .max)
        }
        return (ordered.map(\.name), ordered.map { $0.color.swatch })
    }

    private var chartTitle: String {
        if range == .today { return "Today by hour (active minutes)" }
        switch metric {
        case .time: return unitIsMinutes ? "Active minutes per day" : "Active hours per day"
        case .prompts: return "Prompts per day"
        case .tokens: return "Tokens written per day (thousands)"
        }
    }

    private var chartCard: some View {
        let scale = colorScale
        let data = points
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(chartTitle).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if range != .today {
                    Picker("Metric", selection: $metric) {
                        ForEach(ActivityMetric.allCases) { Text($0.title).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 270)
                    .controlSize(.small)
                }
            }
            Chart(data) { p in
                BarMark(x: .value("Time", p.x, unit: range == .today ? .hour : .day),
                        y: .value(yLabel, p.value))
                    .foregroundStyle(by: .value("Profile", p.name))
                    .cornerRadius(3)
                    .opacity(hoveredKey == nil || hoveredKey == p.key ? 1 : 0.4)
            }
            .chartForegroundStyleScale(domain: scale.domain, range: scale.range)
            .chartXScale(domain: xDomain)
            .chartLegend(position: .bottom, alignment: .leading, spacing: 10)
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                    AxisValueLabel()
                }
            }
            .chartXAxis {
                if range == .today {
                    AxisMarks(values: .stride(by: .hour, count: 3)) { _ in
                        AxisValueLabel(format: .dateTime.hour())
                    }
                } else {
                    AxisMarks(values: .stride(by: .day, count: range == .month ? 5 : 1)) { _ in
                        AxisValueLabel(format: range == .month ? .dateTime.day().month(.abbreviated) : .dateTime.weekday(.abbreviated))
                    }
                }
            }
            .chartOverlay { proxy in
                GeometryReader { geo in
                    Rectangle().fill(.clear).contentShape(Rectangle())
                        .onContinuousHover { phase in
                            switch phase {
                            case .active(let location):
                                let x = location.x - geo[proxy.plotAreaFrame].origin.x
                                if let date: Date = proxy.value(atX: x) {
                                    hoveredKey = range == .today
                                        ? "\(Calendar.current.component(.hour, from: date))" : ActivityLog.key(date)
                                }
                            case .ended:
                                hoveredKey = nil
                            }
                        }
                }
            }
            .frame(height: 220)
            .overlay(alignment: .topTrailing) { tooltip }
        }
        .padding(16)
        .cardBackground()
    }

    @ViewBuilder
    private var tooltip: some View {
        if let key = hoveredKey, range != .today, let day = ActivityLog.date(key) {
            let items = rows.compactMap { r -> (String, ProfileColor, DayStats)? in
                guard let d = store.insights.days[key]?[r.id], d.active >= 1 || d.prompts > 0 else { return nil }
                return (r.name, r.color, d)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(day.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
                    .font(.system(size: 11, weight: .semibold))
                if items.isEmpty { Text("No activity").font(.system(size: 11)).foregroundStyle(.secondary) }
                ForEach(items, id: \.0) { name, color, d in
                    HStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 2).fill(color.swatch).frame(width: 8, height: 8)
                        Text(name)
                        Spacer(minLength: 12)
                        Text("\(d.active.durationString) · \(d.prompts) prompts · \(d.tokens.compactString)")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.system(size: 11))
                }
            }
            .padding(10)
            .frame(minWidth: 240)
            .background(RoundedRectangle(cornerRadius: 8).fill(.regularMaterial))
            .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
            .allowsHitTesting(false)
        }
    }

    // MARK: Breakdown (the chart's table view)

    private func breakdown(_ total: DayStats) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("By profile").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Group {
                    Text("Time").frame(width: 70, alignment: .trailing)
                    Text("Prompts").frame(width: 64, alignment: .trailing)
                    Text("Tokens").frame(width: 64, alignment: .trailing)
                    Text("Share").frame(width: 46, alignment: .trailing)
                }
                .font(.system(size: 10.5, weight: .medium)).foregroundStyle(.tertiary)
            }
            .padding(.bottom, 6)
            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                HStack(spacing: 12) {
                    ProfileIcon(color: r.color, running: r.profile.map(store.isRunning) ?? false, size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(r.name).font(.system(size: 13, weight: .semibold))
                        Text(r.profile.flatMap(store.account(of:))?.email ?? " ")
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    .frame(width: 200, alignment: .leading)
                    GeometryReader { geo in
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.primary.opacity(0.06))
                            Capsule().fill(r.color.swatch.gradient)
                                .frame(width: max(4, geo.size.width * r.stats.active / max(rows.first?.stats.active ?? 1, 1)))
                        }
                    }
                    .frame(height: 8)
                    Text(r.stats.active.durationString).font(.system(size: 13, weight: .semibold)).monospacedDigit()
                        .frame(width: 70, alignment: .trailing)
                    Text("\(r.stats.prompts)").font(.system(size: 12)).monospacedDigit()
                        .frame(width: 64, alignment: .trailing)
                    Text(r.stats.tokens.compactString).font(.system(size: 12)).monospacedDigit()
                        .frame(width: 64, alignment: .trailing)
                    Text("\(Int((r.stats.active / max(total.active, 1) * 100).rounded()))%")
                        .font(.system(size: 12)).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: 46, alignment: .trailing)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
                if i < rows.count - 1 { Divider() }
            }
        }
        .padding(16)
        .cardBackground()
    }

    // MARK: Projects, hours, sessions

    private var projectsCard: some View {
        let projects = Array(store.insights.projects(in: keys).prefix(6))
        let top = projects.first?.seconds ?? 1
        return VStack(alignment: .leading, spacing: 10) {
            Text("Top projects").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
            if projects.isEmpty {
                Text("No Claude Code projects in this range.").font(.system(size: 12)).foregroundStyle(.secondary)
            }
            ForEach(projects) { p in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        ForEach(p.profileIDs, id: \.self) { id in
                            Circle().fill((store.profiles.first { $0.id == id }?.color ?? .orange).swatch).frame(width: 7, height: 7)
                        }
                        Text(p.name).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Spacer()
                        Text("\(p.seconds.durationString) · \(p.prompts) prompts")
                            .font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                    }
                    GeometryReader { geo in
                        // Neutral: a series color here would read as one profile.
                        Capsule().fill(Color.secondary.opacity(0.4))
                            .frame(width: max(3, geo.size.width * p.seconds / max(top, 1)), height: 4)
                    }
                    .frame(height: 4)
                }
                .help(p.cwd)
                .contextMenu {
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: p.cwd)]) }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardBackground()
    }

    private struct HourPoint: Identifiable {
        var id: String { "\(name)-\(hour)" }
        let hour: Int
        let name: String
        let minutes: Double
    }

    /// When in the day you work, over the whole range.
    private var hoursCard: some View {
        let scale = colorScale
        let from = (keys.first.flatMap(ActivityLog.date) ?? Date()).timeIntervalSince1970
        let to = from + Double(range.days) * 86_400
        let data = rows.flatMap { r in
            Spans.byHour(store.insights.spans[r.id] ?? [], from: from, to: to).enumerated().compactMap { h, s in
                s >= 1 ? HourPoint(hour: h, name: r.name, minutes: s / 60 / Double(range.days)) : nil
            }
        }
        let peak = Dictionary(grouping: data, by: \.hour).mapValues { $0.reduce(0) { $0 + $1.minutes } }.max { $0.value < $1.value }?.key
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(range == .today ? "When you worked (minutes)" : "When you work (minutes per day)")
                    .font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                if let peak {
                    Text("Busiest around \(hourLabel(peak))").font(.system(size: 11)).foregroundStyle(.secondary)
                }
            }
            Chart(data) { p in
                BarMark(x: .value("Hour", p.hour), y: .value("Minutes", p.minutes))
                    .foregroundStyle(by: .value("Profile", p.name))
                    .cornerRadius(2)
            }
            .chartForegroundStyleScale(domain: scale.domain, range: scale.range)
            .chartLegend(.hidden)
            .chartXScale(domain: -0.5...23.5)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18]) { v in
                    AxisValueLabel { if let h = v.as(Int.self) { Text(hourLabel(h)) } }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { _ in
                    AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                    AxisValueLabel()
                }
            }
            .frame(height: 150)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .cardBackground()
    }

    private func hourLabel(_ h: Int) -> String {
        let date = Calendar.current.date(bySettingHour: h, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(.dateTime.hour())
    }

    private var sessionsCard: some View {
        let list = Array(store.insights.sessions(in: keys).prefix(8))
        let set = Set(keys)
        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Recent sessions").font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary)
                Spacer()
                Text("Click one to continue it in its profile").font(.system(size: 11)).foregroundStyle(.tertiary)
            }
            .padding(.bottom, 8)
            ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                let profile = store.profiles.first { $0.id == s.profileID }
                let secs = s.activeByDay.filter { set.contains($0.key) }.values.reduce(0, +)
                let prompts = s.promptsByDay.filter { set.contains($0.key) }.values.reduce(0, +)
                SessionButton(enabled: s.continueURL != nil && profile != nil,
                              help: "Continue “\(s.title)” in \(profile?.displayName ?? "its profile")",
                              action: { store.openSession(s) }) {
                HStack(spacing: 10) {
                    Circle().fill((profile?.color ?? .orange).swatch).frame(width: 8, height: 8)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(s.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Text("\(s.project) · \(profile?.displayName ?? "Removed profile")")
                            .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 10)
                    Text(Date().timeIntervalSince1970 - s.end < 5 * 60 ? "Active now"
                         : Date(timeIntervalSince1970: s.end).formatted(.relative(presentation: .named)))
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                        .frame(width: 110, alignment: .trailing)
                    Text(secs.durationString).font(.system(size: 12, weight: .medium)).monospacedDigit()
                        .frame(width: 64, alignment: .trailing)
                    Text("\(prompts) prompts").font(.system(size: 11)).foregroundStyle(.secondary).monospacedDigit()
                        .frame(width: 80, alignment: .trailing)
                    Image(systemName: "arrow.up.forward.app")
                        .font(.system(size: 12))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 7)
                }
                if i < list.count - 1 { Divider() }
            }
        }
        .padding(16)
        .cardBackground()
    }

    // MARK: Export

    private func exportCSV() {
        let names = Dictionary(store.profiles.map { ($0.id, $0.displayName) }, uniquingKeysWith: { a, _ in a })
        let accounts = Dictionary(store.profiles.compactMap { p in store.account(of: p).map { (p.id, $0.email) } },
                                  uniquingKeysWith: { a, _ in a })
        let csv = InsightsBuilder.csv(store.insights, keys: keys, names: names, accounts: accounts)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Claude activity \(keys.first ?? "") to \(keys.last ?? "").csv"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try csv.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            store.errorMessage = "Couldn't save the file: \(error.localizedDescription)"
        }
    }
}

/// A row that continues a session when clicked, with a hover highlight.
private struct SessionButton<Label: View>: View {
    let enabled: Bool
    let help: String
    let action: () -> Void
    @ViewBuilder let label: () -> Label
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            label()
                .padding(.horizontal, 6)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(hovering && enabled ? 0.06 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .onHover { hovering = $0 }
        .help(help)
    }
}

private struct StatTile: View {
    let title: String
    let value: String
    let change: Double?
    let against: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title.uppercased())
                .font(.system(size: 10, weight: .semibold)).tracking(0.4)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 24, weight: .bold)).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.6)
            HStack(spacing: 4) {
                if let change {
                    Image(systemName: change >= 0 ? "arrow.up.right" : "arrow.down.right")
                        .font(.system(size: 9, weight: .bold))
                    Text("\(abs(Int((change * 100).rounded())))%").monospacedDigit()
                    Text("vs \(against)").foregroundStyle(.tertiary)
                } else {
                    Text(against).foregroundStyle(.secondary)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardBackground()
    }
}

private extension View {
    func cardBackground() -> some View {
        background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.primary.opacity(0.035)))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.06)))
    }
}
