import SwiftUI

/// List view: one row per profile with type, status and last use. Built from
/// plain stacks rather than `Table`, which blanked the whole split view here.
struct ProfileTable: View {
    @EnvironmentObject private var store: ProfileStore
    let profiles: [Profile]
    let edit: (Profile) -> Void
    let remove: (Profile) -> Void
    /// Title of the add row at the bottom; nil hides it.
    var newProfile: String? = nil
    var onNew: () -> Void = {}
    @State private var width: CGFloat = 900
    @State private var hoveringNew = false

    /// Columns drop out as the window narrows: last used, then type, then limits.
    private var columns: ProfileRow.Columns {
        let limits = store.limitsEnabled && width >= 600
        let extra = limits ? ProfileRow.limitsWidth : 0
        return ProfileRow.Columns(type: width >= 560 + extra, lastUsed: width >= 700 + extra, limits: limits)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ForEach(Array(profiles.enumerated()), id: \.element.id) { i, p in
                ProfileRow(profile: p,
                           type: store.type(of: p),
                           running: store.isRunning(p),
                           busy: store.isBusy(p),
                           outdated: store.isOutdated(p),
                           signedOut: store.isSignedOut(p),
                           account: store.account(of: p),
                           selected: store.selectedID == p.id,
                           limits: store.limits[p.id],
                           limitsNote: store.limitsNote(of: p),
                           columns: columns,
                           actions: actions(for: p))
                    .equatable()
                    .id(p.id)
                if i < profiles.count - 1 { Divider().padding(.leading, 60) }
            }
            if let newProfile {
                if !profiles.isEmpty { Divider() }
                Button(action: onNew) {
                    HStack(spacing: 12) {
                        ZStack {
                            Circle().fill(Color.accentColor.opacity(hoveringNew ? 0.22 : 0.13)).frame(width: 34, height: 34)
                            Image(systemName: "plus").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accentColor)
                        }
                        Text(newProfile).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.accentColor)
                        Text("Another Claude account with its own sign-in")
                            .font(.system(size: 12)).foregroundStyle(.secondary)
                        Spacer()
                        Text("⌘N").font(.system(size: 11, design: .rounded)).foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .background(Color.accentColor.opacity(hoveringNew ? 0.06 : 0))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .onHover { hoveringNew = $0 }
                .accessibilityLabel(newProfile)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(nsColor: .separatorColor).opacity(0.7))
        )
        .shadow(color: .black.opacity(0.04), radius: 3, y: 1)
        .background(GeometryReader { geo in
            Color.clear
                .onAppear { width = geo.size.width }
                .onChange(of: geo.size.width) { width = $0 }
        })
    }

    private var header: some View {
        HStack(spacing: 0) {
            Text("PROFILE").frame(maxWidth: .infinity, alignment: .leading).padding(.leading, 46)
                .layoutPriority(1)
            if columns.type { Text("TYPE").frame(width: ProfileRow.typeWidth, alignment: .leading) }
            if columns.limits { Text("LIMITS").frame(width: ProfileRow.limitsWidth, alignment: .leading) }
            Text("STATUS").frame(width: ProfileRow.statusWidth, alignment: .leading)
            if columns.lastUsed { Text("LAST USED").frame(width: ProfileRow.usedWidth, alignment: .leading) }
            Color.clear.frame(width: ProfileRow.actionWidth)
        }
        .font(.system(size: 10, weight: .semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }

    private func actions(for p: Profile) -> CardActions {
        CardActions(
            launch: { store.launch(p) },
            quit: { store.quit(p) },
            edit: { edit(p) },
            setColor: { store.setColor(p, $0) },
            setType: { store.setType(p, $0) },
            types: { store.types },
            reveal: { store.reveal(p) },
            revealConfig: { store.revealCodeConfig(p) },
            copyCommand: { store.copyLaunchCommand(p) },
            remove: { remove(p) },
            details: { store.requestDetails(p) },
            quitOthers: { store.quitOthers(p) },
            select: { store.selectedID = p.id })
    }
}

struct ProfileRow: View, Equatable {
    struct Columns: Equatable { var type = true; var lastUsed = true; var limits = false }

    static let typeWidth: CGFloat = 130
    static let statusWidth: CGFloat = 110
    static let usedWidth: CGFloat = 100
    static let limitsWidth: CGFloat = 190
    static let actionWidth: CGFloat = 104

    let profile: Profile
    let type: ProfileType?
    let running: Bool
    let busy: Bool
    let outdated: Bool
    var signedOut = false
    var account: AccountInfo?
    var selected = false
    var limits: PlanLimits?
    var limitsNote: String?
    let columns: Columns
    let actions: CardActions
    @State private var hovering = false

    static func == (a: ProfileRow, b: ProfileRow) -> Bool {
        a.profile == b.profile && a.type == b.type && a.running == b.running
            && a.busy == b.busy && a.outdated == b.outdated && a.signedOut == b.signedOut
            && a.columns == b.columns && a.account == b.account && a.selected == b.selected
            && a.limits == b.limits && a.limitsNote == b.limitsNote
    }

    var body: some View {
        HStack(spacing: 0) {
            HStack(spacing: 12) {
                ProfileIcon(color: profile.color, running: running, busy: busy, size: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text(profile.displayName).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(account?.email ?? (profile.note.isEmpty ? (profile.isDefault ? "Your main Claude install" : "Isolated profile") : profile.note))
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)
            if columns.type {
            Group {
                if let type {
                    TypeBadge(type: type)
                } else if profile.isDefault {
                    PlainBadge(text: "Main install", symbol: "house.fill")
                } else {
                    Text("—").foregroundStyle(.tertiary)
                }
            }
            .frame(width: Self.typeWidth, alignment: .leading)
            }
            if columns.limits {
                LimitSummary(limits: limits, note: limitsNote, resetWidth: 60)
                    .padding(.trailing, 16)
                    .frame(width: Self.limitsWidth, alignment: .leading)
            }
            StatusLabel(running: running, busy: busy, outdated: outdated, lastUsed: nil, signedOut: signedOut)
                .frame(width: Self.statusWidth, alignment: .leading)
            if columns.lastUsed {
                Text(RelativeTime.short(profile.lastUsed))
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(width: Self.usedWidth, alignment: .leading)
            }
            HStack(spacing: 6) {
                Menu {
                    ProfileMenu(profile: profile, running: running, actions: actions)
                } label: {
                    Image(systemName: "ellipsis").foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hovering ? 1 : 0)
                Button(running ? "Focus" : "Launch", action: actions.launch)
                    .buttonStyle(.borderedProminent)
                    .tint(running ? Color.gray : profile.color.swatch)
                    .controlSize(.small)
                    .disabled(busy)
            }
            .frame(width: Self.actionWidth, alignment: .trailing)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(selected ? Color.accentColor.opacity(0.13) : hovering ? Color.primary.opacity(0.04) : Color.clear)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { actions.launch() }
        .simultaneousGesture(TapGesture().onEnded { actions.select() })
        .contextMenu { ProfileMenu(profile: profile, running: running, actions: actions) }
    }
}
