import AppKit
import SwiftUI

// MARK: - Profile icon

/// The tinted Claude icon with a live status dot.
struct ProfileIcon: View {
    let color: ProfileColor
    var running = false
    var busy = false
    var size: CGFloat = 52

    var body: some View {
        Image(nsImage: IconFactory.icon(for: color, size: size > 64 ? 256 : 128))
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .shadow(color: .black.opacity(0.18), radius: size * 0.06, y: size * 0.03)
            .overlay(alignment: .bottomTrailing) {
                if busy {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                        .frame(width: 16, height: 16)
                        .padding(2)
                        .background(Circle().fill(.regularMaterial))
                        .offset(x: 4, y: 4)
                } else if running {
                    Circle()
                        .fill(Color.green)
                        .frame(width: size * 0.26, height: size * 0.26)
                        .overlay(Circle().strokeBorder(Color(nsColor: .controlBackgroundColor), lineWidth: max(2, size * 0.05)))
                        .offset(x: size * 0.06, y: size * 0.06)
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: running)
    }
}

// MARK: - Types

/// A type's symbol on a rounded square in its color.
struct TypeGlyph: View {
    let symbol: String
    let color: ProfileColor
    var size: CGFloat = 22

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(LinearGradient(colors: [color.swatch, color.swatch.opacity(0.78)],
                                 startPoint: .top, endPoint: .bottom))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: symbol)
                    .font(.system(size: size * 0.5, weight: .semibold))
                    .foregroundStyle(.white)
            )
    }
}

struct TypeBadge: View {
    let type: ProfileType

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: type.symbol).font(.system(size: 9, weight: .bold))
            Text(type.name).font(.system(size: 11, weight: .semibold))
        }
        .lineLimit(1)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(type.profileColor.swatch)
        .background(Capsule().fill(type.profileColor.swatch.opacity(0.14)))
    }
}

struct PlainBadge: View {
    let text: String
    var symbol: String?

    var body: some View {
        HStack(spacing: 4) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
            Text(text).font(.system(size: 11, weight: .semibold))
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .foregroundStyle(.secondary)
        .background(Capsule().fill(Color.secondary.opacity(0.12)))
    }
}

// MARK: - Status

struct StatusLabel: View {
    let running: Bool
    let busy: Bool
    let outdated: Bool
    let lastUsed: Date?
    var signedOut = false

    var body: some View {
        HStack(spacing: 6) {
            if busy {
                Text("Working…")
            } else if signedOut {
                // Running or not, the account needs attention first.
                Image(systemName: running ? "circle.fill" : "exclamationmark.circle.fill")
                    .font(.system(size: running ? 7 : 11))
                    .foregroundStyle(Color.orange)
                Text("Not signed in").foregroundStyle(running ? .primary : .secondary)
            } else if running {
                Circle().fill(Color.green).frame(width: 7, height: 7)
                Text("Running").foregroundStyle(.primary)
            } else if outdated {
                Image(systemName: "arrow.down.circle").foregroundStyle(Color.accentColor)
                Text("Updates on launch")
            } else {
                Text(RelativeTime.lastUsed(lastUsed))
            }
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

enum RelativeTime {
    private static let formatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.unitsStyle = .short
        return f
    }()

    static func lastUsed(_ date: Date?) -> String {
        guard let date else { return "Never opened" }
        if Date().timeIntervalSince(date) < 60 { return "Used just now" }
        return "Used " + formatter.localizedString(for: date, relativeTo: Date())
    }

    static func short(_ date: Date?) -> String {
        guard let date else { return "—" }
        if Date().timeIntervalSince(date) < 60 { return "Just now" }
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Color picker

/// The palette in two rows, plus a custom color well and the chosen color's
/// name underneath.
struct ColorRow: View {
    @Binding var color: ProfileColor

    private static let perRow = 10
    private let columns = Array(repeating: GridItem(.fixed(24), spacing: 8), count: ColorRow.perRow)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                ForEach(ProfileColor.palette) { c in
                    Button { color = c } label: { Swatch(color: c, selected: c == color) }
                        .buttonStyle(.plain)
                        .help(c.title)
                        .accessibilityLabel(c.title)
                        .accessibilityAddTraits(c == color ? .isSelected : [])
                }
            }
            HStack(spacing: 8) {
                ZStack {
                    if color.isCustom {
                        Swatch(color: color, selected: true)
                    }
                    ColorPicker("Custom color", selection: Binding(
                        get: { color.swatch },
                        set: { color = .custom(NSColor($0)) }
                    ), supportsOpacity: false)
                    .labelsHidden()
                    .opacity(color.isCustom ? 0.02 : 1)
                }
                .help("Pick any color")
                Text(color.isCustom ? "Custom \(color.rawValue)" : color.title)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
        // Lines the field label up with the first row of swatches.
        .alignmentGuide(.firstTextBaseline) { _ in 16 }
    }
}

struct Swatch: View {
    let color: ProfileColor
    let selected: Bool

    var body: some View {
        Circle()
            .fill(color.swatch)
            .frame(width: 22, height: 22)
            .overlay(Circle().strokeBorder(.white.opacity(selected ? 0.95 : 0), lineWidth: 2))
            .overlay(Circle().strokeBorder(color.swatch, lineWidth: selected ? 2 : 0).padding(-3))
            .contentShape(Circle())
            .animation(.easeOut(duration: 0.12), value: selected)
    }
}

// MARK: - Symbol picker

struct SymbolGrid: View {
    @Binding var symbol: String
    let tint: ProfileColor

    private let columns = Array(repeating: GridItem(.fixed(30), spacing: 6), count: 10)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(ProfileType.symbols, id: \.self) { s in
                let selected = s == symbol
                Button { symbol = s } label: {
                    Image(systemName: s)
                        .font(.system(size: 13, weight: .medium))
                        .frame(width: 30, height: 30)
                        .foregroundStyle(selected ? Color.white : Color.secondary)
                        .background(
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .fill(selected ? tint.swatch : Color.secondary.opacity(0.1))
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(s.replacingOccurrences(of: ".fill", with: "").replacingOccurrences(of: ".", with: " "))
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

// MARK: - Layout helpers

/// Wraps children onto new lines, like text.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > maxWidth {
                y += rowHeight + spacing
                x = 0
                rowHeight = 0
            }
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowHeight: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += rowHeight + spacing
                x = bounds.minX
                rowHeight = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }
}

struct VisualEffect: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .popover

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
    }
}

// MARK: - Callout and empty state

struct Callout<Actions: View>: View {
    let icon: String
    let tint: Color
    let title: String
    let message: String
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 30, height: 30)
                .background(Circle().fill(tint.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .semibold))
                Text(message)
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) { actions() }
                .controlSize(.small)
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(tint.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        )
    }
}

struct EmptyState<Action: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder let action: () -> Action

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title).font(.title3.weight(.semibold))
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            action().padding(.top, 4)
        }
        .frame(maxWidth: .infinity, minHeight: 280)
    }
}


// MARK: - New profile card

/// The last tile in the grid: a big, obvious way to add another account.
struct NewProfileCard: View {
    let title: String
    let tint: Color
    /// Matches the profile cards beside it.
    var height: CGFloat = ProfileCard.height
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 12) {
                ZStack {
                    Circle()
                        .fill(tint.opacity(hovering ? 0.24 : 0.14))
                        .frame(width: 58, height: 58)
                    Image(systemName: "plus")
                        .font(.system(size: 24, weight: .semibold))
                        .foregroundStyle(tint)
                }
                .scaleEffect(hovering ? 1.06 : 1)
                VStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("Another Claude account with its own sign-in, chats and settings")
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Text("⌘N")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.secondary.opacity(0.12)))
            }
            .padding(.horizontal, 22)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(tint.opacity(hovering ? 0.08 : 0.035))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(tint.opacity(hovering ? 0.85 : 0.45),
                                  style: StrokeStyle(lineWidth: 1.5, dash: [7, 5]))
            )
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .scaleEffect(hovering ? 1.012 : 1)
        .animation(.spring(response: 0.25, dampingFraction: 0.8), value: hovering)
        .onHover { hovering = $0 }
        .help("Create a profile (⌘N)")
        .accessibilityLabel(title)
    }
}

/// Live reordering while a card is dragged over another.
struct ReorderDropDelegate: DropDelegate {
    let target: String
    @Binding var dragging: String?
    let current: [String]
    let commit: ([String]) -> Void

    func dropEntered(info: DropInfo) {
        guard let moving = dragging, moving != target else { return }
        let next = ProfileOrder.move(moving, to: target, in: current)
        if next != current { commit(next) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }

    func performDrop(info: DropInfo) -> Bool {
        dragging = nil
        return true
    }
}
