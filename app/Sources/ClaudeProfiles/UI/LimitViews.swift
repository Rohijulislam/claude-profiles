import SwiftUI

// Views for plan limits (see PlanLimits): a thin meter per window, compact
// two-line meters for cards, lists and the menu bar, and the full breakdown
// for the details panel. Countdowns tick on their own every 30 seconds.

/// The meter itself. Gray while there's room; orange from 75%, red from 90%,
/// always next to its percentage so color is never the only cue.
struct LimitBar: View {
    let percent: Double
    var height: CGFloat = 4

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.09))
                Capsule()
                    .fill(LimitStyle.fill(percent))
                    .frame(width: percent <= 0 ? 0 : max(height, geo.size.width * min(percent, 100) / 100))
            }
        }
        .frame(height: height)
        .animation(.easeOut(duration: 0.3), value: percent)
        .accessibilityHidden(true)
    }
}

enum LimitStyle {
    static func fill(_ percent: Double) -> Color {
        percent >= 90 ? Color(nsColor: .systemRed) : percent >= 75 ? Color(nsColor: .systemOrange) : Color.primary.opacity(0.42)
    }

    static func text(_ percent: Double) -> Color {
        percent >= 90 ? Color(nsColor: .systemRed) : .primary
    }

    static func percent(_ w: LimitWindow) -> String { "\(Int(w.percent.rounded()))%" }

    /// "Resets in 2 hr 14 min, at 3:40 PM", or why there's no reset time.
    static func reset(_ w: LimitWindow, now: Date) -> String {
        if let r = w.resetsAt { return ResetTime.long(r, now: now) }
        if w.key == "extra_usage" { return "Monthly" }
        return w.isSession ? "Starts with your next message" : "Not started"
    }

    static func help(_ limits: PlanLimits, now: Date) -> String {
        limits.windows.map { "\($0.title): \(percent($0)) used. \(reset($0, now: now))." }
            .joined(separator: "\n")
    }
}

/// "5h ▬▬▬▬ 63%  2h 14m" in one line.
struct LimitLine: View {
    let window: LimitWindow
    let now: Date
    var showsReset = true
    var labelWidth: CGFloat = 16
    var resetWidth: CGFloat = 60

    var body: some View {
        HStack(spacing: 6) {
            Text(window.shortTitle)
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
            LimitBar(percent: window.percent)
                .frame(minWidth: 24)
            Text(LimitStyle.percent(window))
                .foregroundStyle(LimitStyle.text(window.percent))
                .frame(width: 32, alignment: .trailing)
            if showsReset {
                HStack(spacing: 2) {
                    if window.resetsAt != nil {
                        Image(systemName: "arrow.clockwise").font(.system(size: 7.5, weight: .semibold))
                    }
                    Text(window.resetsAt.map { ResetTime.short($0, now: now) } ?? "–")
                        .lineLimit(1)
                }
                .foregroundStyle(.tertiary)
                .frame(width: resetWidth, alignment: .trailing)
            }
        }
        .font(.system(size: 11)).monospacedDigit()
    }
}

/// The 5-hour and weekly lines together, kept current.
struct LimitLines: View {
    let limits: PlanLimits
    var showsReset = true
    var spacing: CGFloat = 4
    var resetWidth: CGFloat = 60

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let current = limits.current(at: ctx.date)
            VStack(alignment: .leading, spacing: spacing) {
                ForEach([current.session, current.weekly].compactMap { $0 }) { w in
                    LimitLine(window: w, now: ctx.date, showsReset: showsReset, resetWidth: resetWidth)
                }
            }
            .help(LimitStyle.help(current, now: ctx.date))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Plan limits")
            .accessibilityValue(LimitStyle.help(current, now: ctx.date))
        }
    }
}

/// A card's or row's limits area: the meters, or one line saying why not.
struct LimitSummary: View {
    let limits: PlanLimits?
    let note: String?
    var showsReset = true
    var resetWidth: CGFloat = 60

    var body: some View {
        if let limits {
            LimitLines(limits: limits, showsReset: showsReset, resetWidth: resetWidth)
        } else if let note {
            Text(note)
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The full breakdown for the details panel and Settings.
struct LimitsBreakdown: View {
    let limits: PlanLimits

    var body: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            let current = limits.current(at: ctx.date)
            VStack(alignment: .leading, spacing: 12) {
                ForEach([current.session, current.weekly].compactMap { $0 }) { w in
                    MainWindowRow(window: w, now: ctx.date)
                }
                if !current.others.isEmpty {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(current.others) { w in
                            HStack(spacing: 8) {
                                Text(w.title).foregroundStyle(.secondary).frame(width: 130, alignment: .leading)
                                LimitBar(percent: w.percent, height: 4)
                                Text(LimitStyle.percent(w)).monospacedDigit()
                                    .foregroundStyle(LimitStyle.text(w.percent))
                                    .frame(width: 36, alignment: .trailing)
                                Text(w.resetsAt.map { ResetTime.short($0, now: ctx.date) } ?? "–")
                                    .foregroundStyle(.tertiary).monospacedDigit()
                                    .frame(width: 64, alignment: .trailing)
                            }
                            .font(.system(size: 11.5))
                            .help("\(w.title): \(LimitStyle.percent(w)) used. \(LimitStyle.reset(w, now: ctx.date)).")
                        }
                    }
                    .padding(.top, 2)
                }
            }
        }
    }

    private struct MainWindowRow: View {
        let window: LimitWindow
        let now: Date

        var body: some View {
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline) {
                    Text(window.title).font(.system(size: 12.5, weight: .medium))
                    if window.isLimited {
                        Text("Limit reached")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(Color(nsColor: .systemRed))
                    }
                    Spacer()
                    Text("\(LimitStyle.percent(window)) used")
                        .font(.system(size: 12.5, weight: .semibold)).monospacedDigit()
                        .foregroundStyle(LimitStyle.text(window.percent))
                }
                LimitBar(percent: window.percent, height: 6)
                Text(LimitStyle.reset(window, now: now))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        }
    }
}

/// "Updated 2 min ago" plus a refresh button.
struct LimitsFreshness: View {
    @EnvironmentObject private var store: ProfileStore
    let fetchedAt: Date?

    var body: some View {
        HStack(spacing: 6) {
            if store.limitsRefreshing {
                ProgressView().controlSize(.mini)
                Text("Updating…")
            } else if let fetchedAt {
                TimelineView(.periodic(from: .now, by: 30)) { ctx in
                    Text(ctx.date.timeIntervalSince(fetchedAt) < 60
                         ? "Updated just now"
                         : "Updated \(RelativeTime.short(fetchedAt).lowercased())")
                }
            }
            Button {
                store.refreshLimits(retry: true)
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.borderless)
            .disabled(store.limitsRefreshing)
            .help("Refresh limits")
        }
        .font(.system(size: 11))
        .foregroundStyle(.secondary)
    }
}

/// How plan limits get read, for the places that turn them on.
enum LimitsCopy {
    static let pitch = "See each account's 5-hour and weekly limits, and when they reset."
    static let privacy = "macOS asks once to let Claude Profiles read Claude's sign-in key from your keychain. Your sign-in stays on this Mac and is only sent to claude.ai, the same way Claude does."
}
