import AppKit
import ApplicationServices
import Carbon

/// Notices ⌘V in other apps, so what was pasted leaves the line, and types
/// ⌘V itself for ⌃⌘1 to ⌃⌘9. Both need the Accessibility permission; without
/// it the line works as before, only nothing leaves it by being pasted.
///
/// It only ever looks for the paste keys. No other key is read or kept.
@MainActor
final class Paste {
    /// The keys of a paste went to another app.
    private let onPaste: () -> Void
    /// Control and V in a terminal, which is how Claude Code takes a picture.
    private let onTerminalPaste: () -> Void
    private var monitor: Any?
    private var trustObserver: NSObjectProtocol?

    /// Marks the ⌘V typed here, which has already been dealt with.
    private static let mark: Int64 = 0x5045_474C // "PEGL"

    init(onPaste: @escaping () -> Void, onTerminalPaste: @escaping () -> Void) {
        self.onPaste = onPaste
        self.onTerminalPaste = onTerminalPaste
        listen()
        // The permission can come or go while the app runs. macOS tells a
        // moment before its own answer changes.
        trustObserver = DistributedNotificationCenter.default().addObserver(
            forName: .init("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                MainActor.assumeIsolated { self?.listen() }
            }
        }
    }

    static var isAllowed: Bool { AXIsProcessTrusted() }

    /// macOS shows its own prompt, with a button to the right settings.
    static func askPermission() {
        AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary)
    }

    /// A monitor set up without the permission stays deaf after it is given,
    /// so it is set up again then.
    private func listen() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard Self.isAllowed else { return }
        monitor = NSEvent.addGlobalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated { self?.pressed(event) }
        }
    }

    private func pressed(_ event: NSEvent) {
        guard !event.isARepeat, event.cgEvent?.getIntegerValueField(.eventSourceUserData) != Self.mark else { return }
        // With Command, as Cyrillic and Greek layouts type Latin letters then.
        switch Self.kind(of: event.modifierFlags, key: event.characters(byApplyingModifiers: .command)) {
        case .paste: onPaste()
        case .terminal where Self.terminals.contains(NSWorkspace.shared.frontmostApplication?.bundleIdentifier ?? ""):
            onTerminalPaste()
        default: break
        }
    }

    enum Kind { case paste, terminal }

    /// ⌘V, and with Shift or Option its variants, such as pasting without
    /// style. Control and V alone is the one for terminals.
    static func kind(of flags: NSEvent.ModifierFlags, key: String?) -> Kind? {
        guard key?.lowercased() == "v" else { return nil }
        let flags = flags.intersection([.command, .control, .option, .shift])
        if flags.contains(.command) { return flags.contains(.control) ? nil : .paste }
        return flags == .control ? .terminal : nil
    }

    private static let terminals: Set<String> = [
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "net.kovidgoyal.kitty",
        "org.alacritty", "com.github.wez.wezterm", "dev.warp.Warp-Stable", "co.zeit.hyper",
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed",
    ]

    /// Types ⌘V into the app in front. Control may still be held down from
    /// ⌃⌘1, so the event says itself that only Command is.
    static func type() {
        let source = CGEventSource(stateID: .combinedSessionState)
        source?.userData = mark
        source?.setLocalEventsFilterDuringSuppressionState(
            [.permitLocalMouseEvents, .permitSystemDefinedEvents], state: .eventSuppressionStateSuppressionInterval)
        let key = CGKeyCode(Shortcut.keyCode(typing: "v") ?? kVK_ANSI_V)
        for down in [true, false] {
            let event = CGEvent(keyboardEventSource: source, virtualKey: key, keyDown: down)
            event?.flags = .maskCommand
            event?.post(tap: .cgSessionEventTap)
        }
    }
}
