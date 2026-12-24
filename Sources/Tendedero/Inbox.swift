import Foundation

/// Where Pegline keeps its own files, and the one macOS screenshot setting it
/// touches.
///
/// Where screenshots are saved is up to macOS and you: the app reads that
/// folder and never changes it.
enum Inbox {
    /// Copied images are saved here, because they can be private.
    static let privateFolder: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("Pegline/Screenshots", isDirectory: true)
    }()

    /// One of Pegline's own files, which goes to the Trash when taken down.
    static func isTemporaryFile(_ url: URL) -> Bool {
        url.standardizedFileURL.path.hasPrefix(privateFolder.standardizedFileURL.path + "/")
    }
}

/// The floating thumbnail after a screenshot. While it shows, macOS holds the
/// file back for about five seconds, and it would hang that much later. So it
/// is off while the app runs, and as it was before once the app quits.
enum FloatingThumbnail {
    private static let domain = "com.apple.screencapture" as CFString
    private static let key = "show-thumbnail" as CFString
    /// What it was before: true, false, or absent when it was never set.
    private static let savedKey = "thumbnailBefore"

    /// The choice in Settings. On unless turned off.
    static var isSkipped: Bool {
        get { !UserDefaults.standard.bool(forKey: "keepThumbnail") }
        set {
            UserDefaults.standard.set(!newValue, forKey: "keepThumbnail")
            if newValue { skip() } else { restore() }
        }
    }

    static func skip() {
        guard isSkipped else { return }
        CFPreferencesAppSynchronize(domain)
        let current = CFPreferencesCopyAppValue(key, domain) as? Bool
        // Already off: by your choice, or left so by a crash, in which case
        // what it was before is still saved.
        guard current != false else { return }
        UserDefaults.standard.set(current.map { $0 ? "on" : "off" } ?? "unset", forKey: savedKey)
        write(false)
    }

    static func restore() {
        guard let before = UserDefaults.standard.string(forKey: savedKey) else { return }
        UserDefaults.standard.removeObject(forKey: savedKey)
        // Turned on again meanwhile: that is your own choice.
        guard CFPreferencesCopyAppValue(key, domain) as? Bool == false else { return }
        write(before == "on" ? true : nil)
    }

    private static func write(_ value: Bool?) {
        CFPreferencesSetAppValue(key, value as CFPropertyList?, domain)
        CFPreferencesAppSynchronize(domain)
    }
}
