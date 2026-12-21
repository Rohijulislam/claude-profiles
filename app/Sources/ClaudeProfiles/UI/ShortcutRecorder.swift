import AppKit
import SwiftUI

/// Click, press the keys, done. ⌫ clears the shortcut, esc cancels.
/// Global shortcuts are paused while recording, so pressing one that's in
/// use records it instead of running it.
struct ShortcutRecorder: View {
    /// What it's set to now (may be a default or a position number).
    let combo: KeyCombo?
    /// Shown dimmed: the combo comes from a default rule, not set by hand.
    var inherited = false
    var placeholder = "Record Shortcut"
    let onRecord: (KeyCombo?) -> Void
    @State private var recording = false
    @State private var rejected = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Button {
                recording.toggle()
            } label: {
                Text(label)
                    .font(.system(size: 12, weight: combo == nil || recording ? .regular : .medium,
                                  design: combo == nil || recording ? .default : .rounded))
                    .foregroundStyle(recording ? Color.accentColor : combo == nil || inherited ? .secondary : .primary)
                    .frame(minWidth: 110)
                    .padding(.horizontal, 8)
                    .frame(height: 24)
                    .background(
                        RoundedRectangle(cornerRadius: 6)
                            .fill(recording ? Color.accentColor.opacity(0.12) : Color.primary.opacity(hovering ? 0.09 : 0.06))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(recording ? Color.accentColor : Color.primary.opacity(0.1), lineWidth: recording ? 1.5 : 1)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .background(recording ? KeyCatcher(onKey: handle, onCancel: { recording = false }) : nil)
            .help(recording ? "Press the keys. ⌫ clears, esc cancels." : "Click to record a new shortcut")
            .accessibilityLabel(recording ? "Recording shortcut" : "Shortcut \(combo?.display ?? "none")")
        }
        .onChange(of: recording) { on in
            if on { GlobalHotKey.shared.suspend() } else { GlobalHotKey.shared.resume() }
        }
        .onDisappear { if recording { GlobalHotKey.shared.resume() } }
    }

    private var label: String {
        if recording { return rejected ? "Add ⌘, ⌃ or ⌥" : "Press keys…" }
        return combo?.display ?? placeholder
    }

    private func handle(_ event: NSEvent) {
        switch event.keyCode {
        case 53:                       // esc
            recording = false
        case 51, 117:                  // delete, forward delete
            onRecord(nil)
            recording = false
        default:
            guard let combo = KeyCombo(event: event), combo.isUsableGlobally else {
                rejected = true
                NSSound.beep()
                return
            }
            rejected = false
            onRecord(combo)
            recording = false
        }
    }
}

/// Takes keyboard focus while recording and hands every key press back,
/// ⌘-combos included (they arrive as key equivalents).
private struct KeyCatcher: NSViewRepresentable {
    let onKey: (NSEvent) -> Void
    let onCancel: () -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.onKey = onKey
        v.onCancel = onCancel
        return v
    }

    func updateNSView(_ view: CatcherView, context: Context) {
        view.onKey = onKey
        view.onCancel = onCancel
    }

    final class CatcherView: NSView {
        var onKey: ((NSEvent) -> Void)?
        var onCancel: (() -> Void)?

        override var acceptsFirstResponder: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            DispatchQueue.main.async { [weak self] in
                guard let self, let window = self.window else { return }
                window.makeFirstResponder(self)
            }
        }

        override func keyDown(with event: NSEvent) { onKey?(event) }

        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            guard window?.firstResponder === self, event.type == .keyDown else { return false }
            onKey?(event)
            return true
        }

        override func resignFirstResponder() -> Bool {
            DispatchQueue.main.async { [weak self] in self?.onCancel?() }
            return true
        }
    }
}
