import AppKit
import SwiftUI

/// Everything a card can do, passed in so the card itself holds only values
/// and can skip redraws when they didn't change (see `.equatable()`).
struct CardActions {
    let launch: () -> Void
    let quit: () -> Void
    let edit: () -> Void
    let setColor: (ProfileColor) -> Void
    let setType: (ProfileType?) -> Void
    let types: () -> [ProfileType]
    let reveal: () -> Void
    let revealConfig: () -> Void
    let copyCommand: () -> Void
    let remove: () -> Void
    let details: () -> Void
    var quitOthers: () -> Void = {}
    var select: () -> Void = {}
}

struct ProfileCard: View, Equatable {
    let profile: Profile
    let type: ProfileType?
    let running: Bool
    let busy: Bool
    let outdated: Bool
    var signedOut = false
    var account: AccountInfo?
    var memory: Int64?
    var selected = false
    /// Plan limits: shown when turned on, as meters or a one-line reason.
    var showsLimits = false
    var limits: PlanLimits?
    var limitsNote: String?
    let actions: CardActions
    @State private var hovering = false

    static func == (a: ProfileCard, b: ProfileCard) -> Bool {
        a.profile == b.profile && a.type == b.type && a.running == b.running
            && a.busy == b.busy && a.outdated == b.outdated && a.signedOut == b.signedOut
            && a.account == b.account && a.memory == b.memory && a.selected == b.selected
            && a.showsLimits == b.showsLimits && a.limits == b.limits && a.limitsNote == b.limitsNote
    }

    static let height: CGFloat = 206
    static let heightWithLimits: CGFloat = 246

    private var tint: Color { profile.color.swatch }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            VStack(alignment: .leading, spacing: 5) {
                Text(profile.displayName)
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .help([account?.summary, profile.note.isEmpty ? nil : profile.note].compactMap { $0 }.joined(separator: "\n"))
                HStack(spacing: 6) {
                    if let type {
                        TypeBadge(type: type)
                    } else if profile.isDefault {
                        PlainBadge(text: "Main install", symbol: "house.fill")
                    }
                }
                .frame(height: 20)
                if showsLimits {
                    LimitSummary(limits: limits, note: limitsNote)
                        .frame(height: 30, alignment: .center)
                        .padding(.top, 4)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 10)
            Spacer(minLength: 10)
            Divider().opacity(0.6)
            footer
        }
        .frame(height: showsLimits ? Self.heightWithLimits : Self.height)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor))
        )
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(running ? tint.opacity(0.65) : Color(nsColor: .separatorColor).opacity(hovering ? 1 : 0.7),
                              lineWidth: running ? 1.5 : 1)
        )
        .shadow(color: .black.opacity(hovering ? 0.13 : 0.05), radius: hovering ? 14 : 4, y: hovering ? 7 : 2)
        .scaleEffect(hovering ? 1.012 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hovering)
        .overlay(
            // Keyboard selection: ↩ opens, Space shows details.
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(Color.accentColor, lineWidth: 2.5)
                .padding(-4)
                .opacity(selected ? 1 : 0)
        )
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { actions.launch() }
        .simultaneousGesture(TapGesture().onEnded { actions.select() })
        .contextMenu { ProfileMenu(profile: profile, running: running, actions: actions) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(profile.displayName), \(running ? "running" : "stopped")")
        .accessibilityAction(named: running ? "Bring to front" : "Launch") { actions.launch() }
    }

    private var subtitle: String {
        if let account { return account.email }
        if !profile.note.isEmpty { return profile.note }
        return profile.isDefault ? "Your main Claude install" : "Isolated profile"
    }

    private var header: some View {
        ZStack(alignment: .top) {
            LinearGradient(colors: [tint.opacity(0.30), tint.opacity(0.06)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            HStack(alignment: .top) {
                ProfileIcon(color: profile.color, running: running, busy: busy, size: 52)
                Spacer()
                Menu {
                    ProfileMenu(profile: profile, running: running, actions: actions)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(.regularMaterial))
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .opacity(hovering ? 1 : 0)
                .help("More")
            }
            .padding(14)
        }
        .frame(height: 80)
    }

    private var footer: some View {
        HStack {
            StatusLabel(running: running, busy: busy, outdated: outdated, lastUsed: profile.lastUsed, signedOut: signedOut)
            if running, let memory, memory > 0 {
                Text(memory.byteString)
                    .font(.system(size: 11)).monospacedDigit()
                    .foregroundStyle(.tertiary)
                    .help("Memory used by this profile and everything it runs")
            }
            Spacer()
            if running {
                Button(action: actions.launch) {
                    Text("Focus").frame(minWidth: 52)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(busy)
            } else {
                Button(action: actions.launch) {
                    Label("Launch", systemImage: "play.fill")
                        .labelStyle(.titleAndIcon)
                        .frame(minWidth: 62)
                }
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .controlSize(.small)
                .disabled(busy)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }
}

/// Shared by the card's ⋯ button, its right-click menu and the list's menu.
struct ProfileMenu: View {
    let profile: Profile
    let running: Bool
    let actions: CardActions

    var body: some View {
        Button(running ? "Bring to Front" : "Launch", action: actions.launch)
        if running && !profile.isDefault {
            Button("Quit", action: actions.quit)
        }
        if running {
            Button("Quit Others", action: actions.quitOthers)
        }
        Divider()
        Button("Details…", action: actions.details)
        if !profile.isDefault {
            Button("Edit…", action: actions.edit)
            Menu("Type") {
                Button {
                    actions.setType(nil)
                } label: {
                    if profile.typeID == nil { Label("None", systemImage: "checkmark") } else { Text("None") }
                }
                Divider()
                ForEach(actions.types()) { t in
                    Button {
                        actions.setType(t)
                    } label: {
                        if t.id == profile.typeID { Label(t.name, systemImage: "checkmark") } else { Text(t.name) }
                    }
                }
            }
            Menu("Color") {
                Picker("Color", selection: Binding(get: { profile.color }, set: { actions.setColor($0) })) {
                    ForEach(ProfileColor.palette) { c in
                        Label { Text(c.title) } icon: { Image(nsImage: IconFactory.menuIcon(for: c)) }
                            .tag(c)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
        Divider()
        Button("Show Data Folder in Finder", action: actions.reveal)
        Button("Show Claude Code Settings", action: actions.revealConfig)
        Button("Copy Terminal Command", action: actions.copyCommand)
        if !profile.isDefault {
            Divider()
            Button("Remove…", role: .destructive, action: actions.remove)
                .disabled(running)
        }
    }
}
