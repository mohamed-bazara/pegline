import AppKit
import ServiceManagement
import SwiftUI

/// The small window you get by opening the app from Finder or Spotlight.
/// Only while it is open does the app have an icon in the Dock and its name
/// at the top left, as macOS gives either both or neither. The line and the
/// menu bar icon never bring them up.
@MainActor
final class SettingsWindow: NSObject, NSWindowDelegate {
    /// What the switches do beyond being remembered.
    struct Actions {
        let line: Line
        let clipboardChanged: () -> Void
        let sizeChanged: (Layout.Size) -> Void
        let menuBarIconChanged: () -> Void
        let changeShortcut: (@escaping () -> Void) -> Void
        let screenshotFolder: () -> URL
    }

    private let actions: Actions
    private var window: NSWindow?

    init(actions: Actions) {
        self.actions = actions
    }

    func owns(_ other: NSWindow?) -> Bool { other != nil && other === window }

    func show() {
        if window == nil {
            let host = NSHostingController(rootView: SettingsView(actions: actions))
            // As tall as it needs, or as the screen allows: then it scrolls.
            let height = min(host.view.fittingSize.height, (NSScreen.main?.visibleFrame.height ?? 800) - 60)
            host.sizingOptions = []
            let window = NSWindow(contentViewController: host)
            window.setContentSize(NSSize(width: SettingsView.width, height: height))
            window.styleMask = [.titled, .closable, .miniaturizable]
            window.title = "Pegline"
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.center()
            self.window = window
        }
        if NSApp.mainMenu == nil { NSApp.mainMenu = Self.menu() }
        NSApp.setActivationPolicy(.regular)
        window?.makeKeyAndOrderFront(nil)
        // Once macOS has taken note of the change, or the menu bar would stay
        // with the app that had it.
        DispatchQueue.main.async { NSApp.activate(ignoringOtherApps: true) }
    }

    /// Closed, the app goes back to being only a line, and nothing of the
    /// window stays in memory.
    func windowWillClose(_ notification: Notification) {
        window = nil
        NSApp.setActivationPolicy(.accessory)
    }

    private static func menu() -> NSMenu {
        let app = NSMenu()
        app.addItem(withTitle: L("About Tendedero"), action: #selector(NSApplication.orderFrontStandardAboutPanel(_:)), keyEquivalent: "")
        app.addItem(.separator())
        app.addItem(withTitle: L("Close Window"), action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        app.addItem(withTitle: L("Quit Tendedero"), action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        let bar = NSMenu()
        let item = NSMenuItem()
        item.submenu = app
        bar.addItem(item)
        return bar
    }
}

private struct SettingsView: View {
    static let width: CGFloat = 440
    let actions: SettingsWindow.Actions

    @State private var menuBarIcon = AppDelegate.showsMenuBarIcon
    @State private var login = SMAppService.mainApp.status == .enabled
    @State private var shortcut = Shortcut.current
    @State private var images = ClipboardWatcher.imagesEnabled
    @State private var text = ClipboardWatcher.textEnabled
    @State private var links = ClipboardWatcher.linksEnabled
    @State private var atOnce = FloatingThumbnail.isSkipped
    @State private var size = Layout.size
    @State private var sounds: Bool
    @State private var allowed = Paste.isAllowed

    init(actions: SettingsWindow.Actions) {
        self.actions = actions
        _sounds = State(initialValue: actions.line.soundOn)
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: $menuBarIcon) {
                    Text(L("Show the icon in the menu bar"))
                    Text(L("Without it, open Tendedero from Finder or Spotlight to get back here."))
                }
                Toggle(L("Open at login"), isOn: $login)
            }
            Section {
                LabeledContent(L("Show line")) {
                    HStack {
                        Text(shortcut?.display ?? L("None"))
                        Button(L("Change…")) { actions.changeShortcut { shortcut = Shortcut.current } }
                    }
                }
                Picker(L("Size"), selection: $size) {
                    Text(L("Small")).tag(Layout.Size.small)
                    Text(L("Medium")).tag(Layout.Size.medium)
                    Text(L("Large")).tag(Layout.Size.large)
                }
                Toggle(L("Sounds"), isOn: $sounds)
            }
            Section(L("Hang what you copy")) {
                Toggle(L("Images"), isOn: $images)
                Toggle(L("Text"), isOn: $text)
                Toggle(L("Links"), isOn: $links)
            }
            Section(L("Screenshots")) {
                LabeledContent(L("Saved in")) {
                    Text(FileManager.default.displayName(atPath: actions.screenshotFolder().path))
                }
                Toggle(isOn: $atOnce) {
                    Text(L("Hang them at once"))
                    Text(L("Turns off the floating thumbnail of macOS while Tendedero runs. It holds each screenshot back for a few seconds."))
                }
            }
            Section(L("Pasting")) {
                LabeledContent {
                    if allowed {
                        Label(L("Allowed"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button(L("Allow…")) { Paste.askPermission() }
                    }
                } label: {
                    Text(Paste.hasOverridePage ? L("System & App Protection Override") : L("Accessibility"))
                    Text(L("Needed so what you paste with ⌘V leaves the line, and so ⌃⌘1 to ⌃⌘9 can paste for you."))
                    if !allowed, Paste.hasOverridePage {
                        Text(L("In System Settings, add Tendedero with + and let it control your entire Mac and all apps."))
                    }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: Self.width)
        .onChange(of: menuBarIcon) { _, on in
            AppDelegate.showsMenuBarIcon = on
            actions.menuBarIconChanged()
        }
        .onChange(of: login) { _, on in
            AppDelegate.setOpensAtLogin(on)
            // It may have been refused.
            login = SMAppService.mainApp.status == .enabled
        }
        .onChange(of: size) { _, size in actions.sizeChanged(size) }
        .onChange(of: sounds) { _, on in actions.line.soundOn = on }
        .onChange(of: images) { _, on in ClipboardWatcher.imagesEnabled = on; actions.clipboardChanged() }
        .onChange(of: text) { _, on in ClipboardWatcher.textEnabled = on; actions.clipboardChanged() }
        .onChange(of: links) { _, on in ClipboardWatcher.linksEnabled = on; actions.clipboardChanged() }
        .onChange(of: atOnce) { _, on in FloatingThumbnail.isSkipped = on }
        // The menu bar icon's menu and System Settings change these as well.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
        .onReceive(Timer.publish(every: 1, tolerance: 0.5, on: .main, in: .common).autoconnect()) { _ in refresh() }
    }

    private func refresh() {
        allowed = Paste.isAllowed
        login = SMAppService.mainApp.status == .enabled
        images = ClipboardWatcher.imagesEnabled
        text = ClipboardWatcher.textEnabled
        links = ClipboardWatcher.linksEnabled
        size = Layout.size
        sounds = actions.line.soundOn
        shortcut = Shortcut.current
    }
}
